import CircuitBreaker from 'opossum';
import { config } from '../config.js';
import { decryptSecret } from '../crypto.js';
import { logger } from '../logger.js';

export interface FieldMapping {
  barcode: string;
  name: string;
  price: string;
  mrp: string;
  gstPct: string;
  stock: string;
}

export interface NormalizedProduct {
  barcode: string;
  name: string;
  category: string;
  price: number;
  mrp: number;
  gstPct: number;
  stock: number;
  isWeighted?: boolean;
}

// ---------- #1 Fast TTL Cache (Redis-compatible interface; swap for ioredis when REDIS_URL is set) ----------
interface CacheEntry<T> {
  value: T;
  expiresAt: number;
}

export class TtlCache {
  private readonly map = new Map<string, CacheEntry<unknown>>();

  get<T>(key: string): T | null {
    const hit = this.map.get(key);
    if (!hit) return null;
    if (Date.now() > hit.expiresAt) {
      this.map.delete(key);
      return null;
    }
    return hit.value as T;
  }

  set<T>(key: string, value: T, ttlSec = 60): void {
    this.map.set(key, { value, expiresAt: Date.now() + ttlSec * 1000 });
  }

  invalidatePrefix(prefix: string): void {
    for (const k of this.map.keys()) {
      if (k.startsWith(prefix)) this.map.delete(k);
    }
  }
}

export const cache = new TtlCache();

// ---------- #24 Circuit Breakers + #29 Explicit 5s Timeout ----------
const breakers = new Map<string, CircuitBreaker<[string, string | undefined, FieldMapping], NormalizedProduct[]>>();

async function fetchExternalCatalog(
  endpoint: string,
  apiKeyEncrypted: string | undefined,
  mapping: FieldMapping
): Promise<NormalizedProduct[]> {
  const headers: Record<string, string> = { accept: 'application/json' };
  if (apiKeyEncrypted) {
    headers.authorization = `Bearer ${decryptSecret(apiKeyEncrypted)}`;
  }
  const res = await fetch(endpoint, {
    headers,
    signal: AbortSignal.timeout(config.STORE_API_TIMEOUT_MS)
  });
  if (!res.ok) {
    throw new Error(`External store API returned HTTP ${res.status}`);
  }
  const body = (await res.json()) as { items?: Record<string, unknown>[] } | Record<string, unknown>[];
  const rawItems = Array.isArray(body) ? body : body.items ?? [];
  return rawItems.map((row) => ({
    barcode: String(row[mapping.barcode] ?? ''),
    name: String(row[mapping.name] ?? 'Unnamed Item'),
    category: String(row.category ?? 'General'),
    price: Number(row[mapping.price] ?? 0),
    mrp: Number(row[mapping.mrp] ?? row[mapping.price] ?? 0),
    gstPct: Number(row[mapping.gstPct] ?? 0),
    stock: Number(row[mapping.stock] ?? 0)
  }));
}

export function getStoreBreaker(storeId: string) {
  let breaker = breakers.get(storeId);
  if (!breaker) {
    breaker = new CircuitBreaker(fetchExternalCatalog, {
      timeout: config.STORE_API_TIMEOUT_MS,
      errorThresholdPercentage: 50,
      resetTimeout: 15_000,
      volumeThreshold: 2
    });
    breaker.on('open', () => logger.warn({ storeId }, 'Circuit breaker OPENED for store inventory API'));
    breaker.on('halfOpen', () => logger.info({ storeId }, 'Circuit breaker HALF-OPEN probing store API'));
    breaker.on('close', () => logger.info({ storeId }, 'Circuit breaker CLOSED — store API recovered'));
    breakers.set(storeId, breaker);
  }
  return breaker;
}

export async function testStoreConnection(
  endpoint: string,
  apiKeyPlain: string | undefined,
  mapping: FieldMapping
): Promise<{ ok: boolean; latencyMs: number; sampleCount: number; error?: string }> {
  const started = Date.now();
  try {
    const headers: Record<string, string> = { accept: 'application/json' };
    if (apiKeyPlain) headers.authorization = `Bearer ${apiKeyPlain}`;
    const res = await fetch(endpoint, {
      headers,
      signal: AbortSignal.timeout(config.STORE_API_TIMEOUT_MS)
    });
    if (!res.ok) {
      return { ok: false, latencyMs: Date.now() - started, sampleCount: 0, error: `HTTP ${res.status}` };
    }
    const json = (await res.json()) as { items?: Record<string, unknown>[] } | Record<string, unknown>[];
    const items = Array.isArray(json) ? json : json.items ?? [];
    const valid = items.filter((r) => r[mapping.barcode] && r[mapping.price] !== undefined).length;
    return { ok: true, latencyMs: Date.now() - started, sampleCount: valid };
  } catch (err) {
    return {
      ok: false,
      latencyMs: Date.now() - started,
      sampleCount: 0,
      error: err instanceof Error ? err.message : 'Connection failed'
    };
  }
}

export function getBreakerState(storeId: string): 'CLOSED' | 'OPEN' | 'HALF_OPEN' {
  const b = breakers.get(storeId);
  if (!b) return 'CLOSED';
  if (b.opened) return 'OPEN';
  if (b.halfOpen) return 'HALF_OPEN';
  return 'CLOSED';
}

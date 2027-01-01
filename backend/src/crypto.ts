import crypto from 'node:crypto';
import { hash, verify } from '@node-rs/argon2';
import { config } from './config.js';

// ---------- #14 Argon2id Password Hashing ----------
const ARGON_OPTIONS = {
  algorithm: 2 as const, // Argon2id
  memoryCost: 19456, // 19 MiB (OWASP baseline, fast on ARM free tier)
  timeCost: 2,
  parallelism: 1
};

export async function hashPassword(plain: string): Promise<string> {
  return hash(plain, ARGON_OPTIONS);
}

export async function verifyPassword(plain: string, passwordHash: string): Promise<boolean> {
  try {
    return await verify(passwordHash, plain);
  } catch {
    return false;
  }
}

// ---------- #15 AES-256-GCM Encryption for Store API Keys ----------
const KEY_BUFFER = Buffer.from(config.ENCRYPTION_KEY_HEX, 'hex');

export function encryptSecret(plain: string): string {
  const iv = crypto.randomBytes(12);
  const cipher = crypto.createCipheriv('aes-256-gcm', KEY_BUFFER, iv);
  const encrypted = Buffer.concat([cipher.update(plain, 'utf8'), cipher.final()]);
  const tag = cipher.getAuthTag();
  return `${iv.toString('hex')}:${tag.toString('hex')}:${encrypted.toString('hex')}`;
}

export function decryptSecret(payload: string): string {
  const [ivHex, tagHex, dataHex] = payload.split(':');
  if (!ivHex || !tagHex || !dataHex) throw new Error('Malformed encrypted payload');
  const decipher = crypto.createDecipheriv('aes-256-gcm', KEY_BUFFER, Buffer.from(ivHex, 'hex'));
  decipher.setAuthTag(Buffer.from(tagHex, 'hex'));
  return Buffer.concat([decipher.update(Buffer.from(dataHex, 'hex')), decipher.final()]).toString('utf8');
}

// ---------- Lightweight HS256 JWT (Zero extra native deps) ----------
export type Role = 'CUSTOMER' | 'GUARD' | 'MALL_ADMIN' | 'SUPER_ADMIN';

export interface AuthTokenPayload {
  sub: string;
  role: Role;
  name: string;
  storeId?: string;
  displayId?: string;
  exp: number;
}

function b64url(input: string | Buffer): string {
  return Buffer.from(input).toString('base64url');
}

export function signToken(payload: Omit<AuthTokenPayload, 'exp'>, ttlSeconds = 60 * 60 * 24): string {
  const header = b64url(JSON.stringify({ alg: 'HS256', typ: 'JWT' }));
  const fullPayload: AuthTokenPayload = { ...payload, exp: Math.floor(Date.now() / 1000) + ttlSeconds };
  const body = b64url(JSON.stringify(fullPayload));
  const sig = crypto.createHmac('sha256', config.JWT_SECRET).update(`${header}.${body}`).digest('base64url');
  return `${header}.${body}.${sig}`;
}

export function verifyToken(token: string): AuthTokenPayload | null {
  try {
    const parts = token.split('.');
    if (parts.length !== 3) return null;
    const [header, body, sig] = parts;
    const expected = crypto.createHmac('sha256', config.JWT_SECRET).update(`${header}.${body}`).digest('base64url');
    const sigBuf = Buffer.from(sig);
    const expBuf = Buffer.from(expected);
    if (sigBuf.length !== expBuf.length || !crypto.timingSafeEqual(sigBuf, expBuf)) return null;
    const decoded = JSON.parse(Buffer.from(body, 'base64url').toString('utf8')) as AuthTokenPayload;
    if (decoded.exp < Math.floor(Date.now() / 1000)) return null;
    return decoded;
  } catch {
    return null;
  }
}

// ---------- Dynamic Rotating 30s E-Bill QR Token (Anti-Screenshot Fraud) ----------
export function generateRotatingQrToken(billNumber: string, nowMs = Date.now()): { token: string; expiresInSec: number } {
  const windowSec = 30;
  const epoch = Math.floor(nowMs / 1000 / windowSec);
  const sig = crypto
    .createHmac('sha256', config.QR_HMAC_SECRET)
    .update(`${billNumber}:${epoch}`)
    .digest('hex')
    .slice(0, 16);
  const expiresInSec = windowSec - (Math.floor(nowMs / 1000) % windowSec);
  return { token: `SQ:${billNumber}:${epoch}:${sig}`, expiresInSec };
}

export function verifyRotatingQrToken(token: string, nowMs = Date.now()): { valid: boolean; billNumber?: string } {
  const parts = token.split(':');
  if (parts.length !== 4 || parts[0] !== 'SQ') return { valid: false };
  const [, billNumber, epochStr, sig] = parts;
  const epoch = Number(epochStr);
  const currentEpoch = Math.floor(nowMs / 1000 / 30);
  if (!Number.isInteger(epoch) || Math.abs(currentEpoch - epoch) > 1) return { valid: false };
  const expected = crypto
    .createHmac('sha256', config.QR_HMAC_SECRET)
    .update(`${billNumber}:${epoch}`)
    .digest('hex')
    .slice(0, 16);
  const a = Buffer.from(sig);
  const b = Buffer.from(expected);
  if (a.length !== b.length || !crypto.timingSafeEqual(a, b)) return { valid: false };
  return { valid: true, billNumber };
}

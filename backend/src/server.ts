import crypto from 'node:crypto';
import Fastify from 'fastify';
import compress from '@fastify/compress';
import cookie from '@fastify/cookie';
import cors from '@fastify/cors';
import rateLimit from '@fastify/rate-limit';
import { Counter, Histogram, Registry } from 'prom-client';
import { z } from 'zod';
import { config } from './config.js';
import {
  encryptSecret,
  generateRotatingQrToken,
  hashPassword,
  signToken,
  verifyPassword,
  verifyRotatingQrToken,
  verifyToken,
  type AuthTokenPayload,
  type Role
} from './crypto.js';
import { logger } from './logger.js';
import { db, type GuardRecord, type OrderRecord, type StoreRecord } from './store/data-store.js';
import { pgStore } from './store/postgres-store.js';
import { cache, getBreakerState, getStoreBreaker, testStoreConnection } from './adapters/inventory-adapter.js';
import { isBrevoConfigured, sendPasswordResetEmail, sendSignupOtpEmail } from './services/email.js';
import {
  createRazorpayOrder,
  isDemoCheckoutAllowed,
  isRazorpayConfigured,
  verifyRazorpayPaymentSignature,
  verifyRazorpayWebhookSignature
} from './services/payments.js';

declare module 'fastify' {
  interface FastifyRequest {
    authUser?: AuthTokenPayload;
    traceId: string;
    startedAtMs: number;
  }
}

function compareSemver(a: string, b: string): number {
  const pa = a.split('.').map((n) => Number(n) || 0);
  const pb = b.split('.').map((n) => Number(n) || 0);
  for (let i = 0; i < 3; i++) {
    if ((pa[i] ?? 0) !== (pb[i] ?? 0)) return (pa[i] ?? 0) - (pb[i] ?? 0);
  }
  return 0;
}

export async function buildServer(opts: { enableRateLimit?: boolean } = {}) {
  await db.seed();

  const app = Fastify({ logger: false, trustProxy: true });

  // ---------- #32 Prometheus p95 Latency Metrics ----------
  const registry = new Registry();
  const httpDuration = new Histogram({
    name: 'skipq_http_request_duration_ms',
    help: 'HTTP request latency in milliseconds',
    labelNames: ['method', 'route', 'status'],
    buckets: [10, 25, 50, 100, 200, 350, 500, 1000, 2500, 5000],
    registers: [registry]
  });
  const httpTotal = new Counter({
    name: 'skipq_http_requests_total',
    help: 'Total HTTP requests',
    labelNames: ['method', 'route', 'status'],
    registers: [registry]
  });

  // ---------- #7 Brotli & Gzip Compression ----------
  await app.register(compress, {
    encodings: ['br', 'gzip', 'deflate'],
    threshold: 256
  });

  // ---------- #19 Secure Cookie Config ----------
  await app.register(cookie, { secret: config.COOKIE_SECRET });

  await app.register(cors, {
    origin: config.ALLOWED_ORIGINS === '*' ? true : config.ALLOWED_ORIGINS.split(','),
    credentials: true
  });

  // ---------- #18 Rate Limiting (HTTP 429) ----------
  if (opts.enableRateLimit !== false) {
    await app.register(rateLimit, {
      max: 120,
      timeWindow: '1 minute'
    });
  }

  // ---------- #27 Structured Logs + #28 Trace ID Hook ----------
  app.addHook('onRequest', async (req, reply) => {
    req.traceId = (req.headers['x-trace-id'] as string) || crypto.randomUUID();
    req.startedAtMs = Date.now();
    reply.header('x-trace-id', req.traceId);
  });

  app.addHook('onResponse', async (req, reply) => {
    const ms = Date.now() - req.startedAtMs;
    const route = req.routeOptions?.url || req.url;
    httpDuration.observe({ method: req.method, route, status: String(reply.statusCode) }, ms);
    httpTotal.inc({ method: req.method, route, status: String(reply.statusCode) });
    logger.info({
      traceId: req.traceId,
      method: req.method,
      route,
      statusCode: reply.statusCode,
      latencyMs: ms,
      userId: req.authUser?.sub,
      storeId: req.authUser?.storeId
    }, 'request completed');
    // Auto-persist every successful mutation to Neon PostgreSQL when connected
    if (
      reply.statusCode < 400 &&
      (req.method === 'POST' || req.method === 'PATCH' || req.method === 'PUT' || req.method === 'DELETE') &&
      !route.includes('/healthz') &&
      !route.includes('/readyz')
    ) {
      db.persist();
    }
  });

  // ---------- #16 Auth & RBAC Middleware ----------
  function parseAuth(req: { headers: Record<string, unknown>; cookies?: Record<string, string | undefined> }): AuthTokenPayload | null {
    const bearer = typeof req.headers.authorization === 'string' && req.headers.authorization.startsWith('Bearer ')
      ? req.headers.authorization.slice(7)
      : undefined;
    const cookieToken = req.cookies?.skipq_session;
    const raw = bearer || cookieToken;
    return raw ? verifyToken(raw) : null;
  }

  function requireAuth(roles?: Role[]) {
    return async (req: import('fastify').FastifyRequest, reply: import('fastify').FastifyReply) => {
      const payload = parseAuth(req);
      if (!payload) return reply.code(401).send({ error: 'Authentication required' });
      if (roles && !roles.includes(payload.role)) {
        return reply.code(403).send({ error: 'Forbidden — insufficient role permissions' });
      }
      req.authUser = payload;
    };
  }

  function setSessionCookie(reply: import('fastify').FastifyReply, token: string, strict = false) {
    reply.setCookie('skipq_session', token, {
      path: '/',
      httpOnly: true,
      secure: config.COOKIE_SECURE || config.NODE_ENV === 'production',
      sameSite: strict ? 'strict' : 'lax',
      maxAge: 60 * 60 * 24
    });
  }

  // ---------- Health, Readiness & Metrics (#31, #32) ----------
  app.get('/healthz', async () => ({ status: 'ok', service: 'skipq-api', uptimeSec: Math.floor(process.uptime()) }));
  app.get('/readyz', async () => ({
    status: 'ready',
    stores: db.stores.size,
    mode: pgStore.isEnabled ? 'neon-postgres' : 'dev-memory',
    integrations: {
      brevoEmail: isBrevoConfigured(),
      razorpay: isRazorpayConfigured(),
      demoCheckout: isDemoCheckoutAllowed()
    }
  }));
  app.get('/metrics', async (_req, reply) => {
    reply.type(registry.contentType);
    return registry.metrics();
  });

  // ---------- AUTH ROUTES (2-Step Email OTP Signup!) ----------
  const pendingSignups = new Map<
    string,
    { name: string; phone: string; passwordHash: string; code: string; expiresAt: number }
  >();

  app.post('/v1/auth/signup/request-otp', { config: { rateLimit: { max: 10, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({
      name: z.string().min(2, 'Enter your full name').max(80),
      email: z.string().email('Enter a valid email address'),
      phone: z.string().max(20).optional(),
      password: z.string().min(4, 'Password must be at least 4 characters').max(128)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: parsed.error.issues[0]?.message || 'Invalid signup details' });
    }

    const emailKey = parsed.data.email.trim().toLowerCase();
    const exists = [...db.users.values()].some((u) => u.email.toLowerCase() === emailKey);
    if (exists) return reply.code(409).send({ error: 'An account with this email already exists' });

    const code = crypto.randomInt(100000, 999999).toString();
    const passwordHash = await hashPassword(parsed.data.password);
    pendingSignups.set(emailKey, {
      name: parsed.data.name.trim(),
      phone: parsed.data.phone?.trim() || '',
      passwordHash,
      code,
      expiresAt: Date.now() + 10 * 60 * 1000
    });

    const emailSent = await sendSignupOtpEmail(emailKey, parsed.data.name.trim(), code);
    const devCode = !emailSent && config.NODE_ENV !== 'production' ? code : undefined;

    if (!emailSent && config.NODE_ENV === 'production') {
      return reply.code(503).send({ error: 'Could not send verification email right now. Please try again.' });
    }

    return {
      ok: true,
      message: 'We sent a 6-digit verification code to your email (valid for 10 minutes).',
      ...(devCode ? { devCode } : {})
    };
  });

  app.post('/v1/auth/signup/verify-otp', { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({
      email: z.string().email(),
      code: z.string().regex(/^\d{6}$/, 'Enter the 6-digit verification code')
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: parsed.error.issues[0]?.message || 'Invalid OTP payload' });
    }

    const emailKey = parsed.data.email.trim().toLowerCase();
    const pending = pendingSignups.get(emailKey);
    if (!pending || pending.code !== parsed.data.code || pending.expiresAt < Date.now()) {
      return reply.code(400).send({ error: 'Invalid or expired verification code' });
    }

    const already = [...db.users.values()].some((u) => u.email.toLowerCase() === emailKey);
    if (already) {
      pendingSignups.delete(emailKey);
      return reply.code(409).send({ error: 'An account with this email already exists' });
    }

    const user = {
      id: `usr-${Date.now()}`,
      email: emailKey,
      phone: pending.phone,
      name: pending.name,
      role: 'CUSTOMER' as Role,
      passwordHash: pending.passwordHash,
      isBanned: false,
      createdAt: new Date().toISOString()
    };
    pendingSignups.delete(emailKey);
    db.users.set(user.id, user);
    db.persist();
    const token = signToken({ sub: user.id, role: user.role, name: user.name });
    setSessionCookie(reply, token);
    return reply.code(201).send({
      token,
      user: { id: user.id, name: user.name, email: user.email, phone: user.phone, role: user.role }
    });
  });

  app.post('/v1/auth/signup', { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } }, async (req, reply) => {
    if (config.NODE_ENV === 'production') {
      return reply.code(403).send({ error: 'Email OTP verification is required to create an account.' });
    }
    const schema = z.object({
      name: z.string().min(2).max(80),
      email: z.string().email(),
      phone: z.string().min(6).max(20).optional(),
      password: z.string().min(4).max(128)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Please fill name, valid email, and password (min 4 chars)' });

    const exists = [...db.users.values()].some((u) => u.email.toLowerCase() === parsed.data.email.toLowerCase());
    if (exists) return reply.code(409).send({ error: 'An account with this email already exists' });

    const user = {
      id: `usr-${Date.now()}`,
      email: parsed.data.email.trim().toLowerCase(),
      phone: parsed.data.phone?.trim() || '+91 ••••••••••',
      name: parsed.data.name.trim(),
      role: 'CUSTOMER' as Role,
      passwordHash: await hashPassword(parsed.data.password),
      isBanned: false,
      createdAt: new Date().toISOString()
    };
    db.users.set(user.id, user);
    const token = signToken({ sub: user.id, role: user.role, name: user.name });
    setSessionCookie(reply, token);
    return reply.code(201).send({
      token,
      user: { id: user.id, name: user.name, email: user.email, phone: user.phone, role: user.role }
    });
  });

  app.get('/v1/auth/me', { preHandler: requireAuth() }, async (req, reply) => {
    const auth = req.authUser!;
    if (auth.role === 'GUARD') {
      const g = db.guards.get(auth.sub);
      if (!g) return reply.code(404).send({ error: 'Guard not found' });
      const st = db.stores.get(g.storeId);
      return {
        role: 'GUARD',
        guard: {
          id: g.id, displayId: g.displayId, fullName: g.fullName,
          assignedGate: g.assignedGate, shift: g.shift,
          storeId: g.storeId, storeCode: st?.code, storeName: st?.name,
          mustResetPassword: g.mustResetPassword
        }
      };
    }
    const u = db.users.get(auth.sub);
    if (!u || u.isBanned) return reply.code(401).send({ error: 'Session invalid' });
    return {
      role: u.role,
      user: {
        id: u.id, name: u.name, email: u.email, phone: u.phone,
        role: u.role, storeId: auth.storeId,
        trust: db.getTrustSummary(u.id)
      }
    };
  });

  app.post('/v1/auth/login', { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({ email: z.string().email(), password: z.string().min(1) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid credentials payload', details: parsed.error.flatten() });

    const user = [...db.users.values()].find((u) => u.email.toLowerCase() === parsed.data.email.toLowerCase());
    if (!user || !(await verifyPassword(parsed.data.password, user.passwordHash))) {
      return reply.code(401).send({ error: 'Invalid email or password' });
    }
    if (user.isBanned) return reply.code(403).send({ error: 'Account suspended' });

    const storeId = user.role === 'MALL_ADMIN' ? 'store-dm' : undefined;
    const token = signToken({ sub: user.id, role: user.role, name: user.name, storeId });
    setSessionCookie(reply, token, user.role === 'SUPER_ADMIN' || user.role === 'MALL_ADMIN');
    return { token, user: { id: user.id, name: user.name, email: user.email, role: user.role, storeId } };
  });

  // ---------- FORGOT & RESET PASSWORD (6-digit one-time OTP, 10-min expiry) ----------
  const resetCodes = new Map<string, { code: string; userId: string; expiresAt: number }>();

  app.post('/v1/auth/forgot-password', { config: { rateLimit: { max: 10, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({ email: z.string().email() });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Please enter a valid email address' });

    const emailKey = parsed.data.email.trim().toLowerCase();
    const user = [...db.users.values()].find((u) => u.email.toLowerCase() === emailKey && !u.isBanned);
    let devCode: string | undefined;

    if (user) {
      const code = crypto.randomInt(100000, 999999).toString();
      resetCodes.set(emailKey, { code, userId: user.id, expiresAt: Date.now() + 10 * 60 * 1000 });
      const emailSent = await sendPasswordResetEmail(user.email, user.name, code);
      logger.info({ userId: user.id, email: emailKey, emailSent }, 'password reset code generated');
      // Only expose devCode outside production when Brevo email isn't configured
      if (!emailSent && config.NODE_ENV !== 'production') {
        devCode = code;
      }
    }

    return {
      ok: true,
      message: 'If an account exists for that email, a 6-digit reset code has been sent (valid for 10 minutes).',
      ...(devCode ? { devCode } : {})
    };
  });

  app.post('/v1/auth/reset-password', { config: { rateLimit: { max: 10, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({
      email: z.string().email(),
      code: z.string().regex(/^\d{6}$/, 'Enter the 6-digit reset code'),
      newPassword: z.string().min(4, 'Password must be at least 4 characters').max(128)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) {
      return reply.code(400).send({ error: parsed.error.issues[0]?.message || 'Invalid reset request' });
    }

    const emailKey = parsed.data.email.trim().toLowerCase();
    const entry = resetCodes.get(emailKey);
    if (!entry || entry.code !== parsed.data.code || entry.expiresAt < Date.now()) {
      return reply.code(400).send({ error: 'Invalid or expired reset code' });
    }

    const user = db.users.get(entry.userId);
    if (!user || user.isBanned) return reply.code(404).send({ error: 'Account not found' });

    user.passwordHash = await hashPassword(parsed.data.newPassword);
    resetCodes.delete(emailKey); // one-time use
    logger.info({ userId: user.id }, 'password reset completed');
    return { ok: true, message: 'Password updated successfully. You can sign in now.' };
  });

  // ---------- CONFLICT-FREE MULTI-TENANT GUARD AUTH ----------
  app.post('/v1/auth/guard/login', { config: { rateLimit: { max: 15, timeWindow: '1 minute' } } }, async (req, reply) => {
    const schema = z.object({
      storeCode: z.string().min(2).max(6),
      localId: z.string().min(1).max(32),
      password: z.string().min(1)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid guard login payload' });

    const code = parsed.data.storeCode.trim().toUpperCase();
    const localId = parsed.data.localId.trim().toUpperCase();
    const store = [...db.stores.values()].find((s) => s.code === code);
    if (!store) return reply.code(404).send({ error: `Store code "${code}" not found` });

    const guard = [...db.guards.values()].find(
      (g) => g.storeId === store.id && (g.localId.toUpperCase() === localId || g.displayId.toUpperCase() === localId)
    );
    if (!guard || !(await verifyPassword(parsed.data.password, guard.passwordHash))) {
      return reply.code(401).send({ error: `Invalid credentials for ${code}-${localId}` });
    }
    if (!guard.isActive) return reply.code(403).send({ error: `Guard ${guard.displayId} is deactivated` });

    const token = signToken({ sub: guard.id, role: 'GUARD', name: guard.fullName, storeId: store.id, displayId: guard.displayId });
    setSessionCookie(reply, token);
    db.addSyncLog(store.id, 'GUARD_LOGIN', `${guard.displayId} signed in`, '200 OK', 12);
    return {
      token,
      guard: {
        id: guard.id,
        displayId: guard.displayId,
        fullName: guard.fullName,
        assignedGate: guard.assignedGate,
        shift: guard.shift,
        storeId: store.id,
        storeCode: store.code,
        storeName: store.name,
        mustResetPassword: guard.mustResetPassword
      }
    };
  });

  app.post('/v1/auth/guard/reset-password', { preHandler: requireAuth(['GUARD']) }, async (req, reply) => {
    const schema = z.object({
      currentPassword: z.string().min(1).optional(),
      newPassword: z.string().min(4).max(128)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'New password must be at least 4 characters' });

    const guard = db.guards.get(req.authUser!.sub);
    if (!guard) return reply.code(404).send({ error: 'Guard not found' });
    if (!guard.mustResetPassword) {
      if (!parsed.data.currentPassword) {
        return reply.code(400).send({ error: 'Current password is required to change your password' });
      }
      const ok = await verifyPassword(parsed.data.currentPassword, guard.passwordHash);
      if (!ok) return reply.code(401).send({ error: 'Current password is incorrect' });
    }
    guard.passwordHash = await hashPassword(parsed.data.newPassword);
    guard.mustResetPassword = false;
    db.addSyncLog(guard.storeId, 'GUARD_PW_RESET', `${guard.displayId} updated password`, '200 OK', 14);
    return { ok: true, displayId: guard.displayId, mustResetPassword: false };
  });

  // ---------- STORES DISCOVERY (#1 Cache, #2 Search, #5 Paginate, Geo Distance) ----------
  app.get('/v1/stores/nearby', async (req) => {
    const query = z.object({
      q: z.string().optional(),
      category: z.string().optional(),
      lat: z.coerce.number().optional(),
      lng: z.coerce.number().optional(),
      page: z.coerce.number().int().min(1).default(1),
      limit: z.coerce.number().int().min(1).max(50).default(20)
    }).parse(req.query);

    const haversineKm = (lat1: number, lng1: number, lat2: number, lng2: number): number => {
      const toRad = (d: number) => (d * Math.PI) / 180;
      const R = 6371;
      const dLat = toRad(lat2 - lat1);
      const dLng = toRad(lng2 - lng1);
      const a = Math.sin(dLat / 2) ** 2 + Math.cos(toRad(lat1)) * Math.cos(toRad(lat2)) * Math.sin(dLng / 2) ** 2;
      return Number((R * 2 * Math.atan2(Math.sqrt(a), Math.sqrt(1 - a))).toFixed(1));
    };

    const cacheKey = `stores:${query.q || ''}:${query.category || ''}:${query.lat ?? ''}:${query.lng ?? ''}:${query.page}:${query.limit}`;
    const hit = cache.get<unknown>(cacheKey);
    if (hit) return hit;

    let list = [...db.stores.values()].filter((s) => s.isActive);
    if (query.category && query.category !== 'All Stores') {
      list = list.filter((s) => s.category.toLowerCase() === query.category!.toLowerCase());
    }
    if (query.q?.trim()) {
      const needle = query.q.trim().toLowerCase();
      list = list.filter((s) => s.name.toLowerCase().includes(needle) || s.branch.toLowerCase().includes(needle));
    }

    const withDist = list.map((s) => ({
      id: s.id,
      code: s.code,
      name: s.name,
      branch: s.branch,
      category: s.category,
      adapterMode: s.adapterMode,
      breakerState: getBreakerState(s.id),
      skuCount: (db.products.get(s.id) || []).length,
      distanceKm: query.lat !== undefined && query.lng !== undefined ? haversineKm(query.lat, query.lng, s.lat, s.lng) : 0.8
    })).sort((a, b) => a.distanceKm - b.distanceKm);

    const total = withDist.length;
    const items = withDist.slice((query.page - 1) * query.limit, query.page * query.limit);

    const result = { items, page: query.page, limit: query.limit, total };
    cache.set(cacheKey, result, 30);
    return result;
  });

  // ---------- PRODUCT LOOKUP (#1 Cache, #5 Paginate) ----------
  app.get('/v1/stores/:storeId/products', async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    const store = db.stores.get(storeId);
    if (!store) return reply.code(404).send({ error: 'Store not found' });

    const q = z.object({
      q: z.string().optional(),
      barcode: z.string().optional(),
      live: z.coerce.boolean().optional(),
      page: z.coerce.number().int().min(1).default(1),
      limit: z.coerce.number().int().min(1).max(50).default(20)
    }).parse(req.query);

    let list = db.products.get(storeId) || [];
    // Live external inventory sync via circuit breaker when requested and store API is configured
    if (q.live && store.apiEndpoint && store.adapterMode !== 'CSV_FALLBACK') {
      const extKey = `ext-catalog:${storeId}`;
      const cachedExt = cache.get<typeof list>(extKey);
      if (cachedExt) {
        list = cachedExt;
      } else {
        try {
          const synced = await getStoreBreaker(storeId).fire(store.apiEndpoint, store.apiKeyEncrypted, store.fieldMapping);
          if (synced.length > 0) {
            list = synced;
            db.products.set(storeId, synced);
            cache.set(extKey, synced, 30);
          }
        } catch (err) {
          logger.warn({ storeId, err }, 'Live store API unavailable — falling back to last synced catalog');
        }
      }
    }
    if (q.barcode) list = list.filter((p) => p.barcode === q.barcode);
    if (q.q?.trim()) {
      const needle = q.q.trim().toLowerCase();
      list = list.filter((p) => p.name.toLowerCase().includes(needle) || p.barcode.includes(needle));
    }
    return {
      storeId,
      items: list.slice((q.page - 1) * q.limit, q.page * q.limit),
      page: q.page,
      limit: q.limit,
      total: list.length
    };
  });

  // ---------- PAYMENTS: RAZORPAY ORDER CREATE & SIGNED WEBHOOK ----------
  app.post('/v1/payments/create-order', { preHandler: requireAuth(['CUSTOMER', 'SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      storeId: z.string().min(1),
      items: z.array(z.object({ barcode: z.string().min(1), qty: z.number().int().min(1).max(99) })).min(1)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid payment order payload' });
    const store = db.stores.get(parsed.data.storeId);
    if (!store) return reply.code(404).send({ error: 'Store not found' });

    const catalog = db.products.get(store.id) || [];
    let totalAmount = 0;
    for (const line of parsed.data.items) {
      const prod = catalog.find((p) => p.barcode === line.barcode);
      if (!prod) return reply.code(404).send({ error: `Barcode ${line.barcode} not found` });
      if (prod.stock < line.qty) return reply.code(409).send({ error: `Insufficient stock for ${prod.name}` });
      totalAmount += prod.price * line.qty;
    }

    try {
      const paymentOrder = await createRazorpayOrder(totalAmount, `sq_${store.code}_${Date.now()}`);
      return { ...paymentOrder, amountInr: totalAmount };
    } catch (err) {
      return reply.code(502).send({ error: err instanceof Error ? err.message : 'Payment gateway error' });
    }
  });

  app.post('/v1/payments/webhook/razorpay', async (req, reply) => {
    const sig = String(req.headers['x-razorpay-signature'] || '');
    const rawBody = JSON.stringify(req.body ?? {});
    if (!verifyRazorpayWebhookSignature(rawBody, sig)) {
      return reply.code(401).send({ error: 'Invalid webhook signature' });
    }
    const payload = req.body as { event?: string; payload?: { payment?: { entity?: { id?: string; order_id?: string } } } };
    if (payload.event === 'payment.captured') {
      const paymentId = payload.payload?.payment?.entity?.id;
      logger.info({ paymentId, orderId: payload.payload?.payment?.entity?.order_id }, 'Razorpay payment captured');
    }
    return { ok: true };
  });

  // ---------- #25 IDEMPOTENT UPI CHECKOUT + ROTATING E-BILL QR ----------
  app.post('/v1/orders/checkout', { preHandler: requireAuth(['CUSTOMER', 'SUPER_ADMIN']) }, async (req, reply) => {
    const idemKey = String(req.headers['idempotency-key'] || '').trim();
    if (!idemKey || idemKey.length < 6) {
      return reply.code(400).send({ error: 'Idempotency-Key header is required (min 6 chars)' });
    }
    const existingIdem = db.idempotency.get(idemKey);
    if (existingIdem) {
      reply.header('x-idempotent-replay', 'true');
      return reply.code(existingIdem.statusCode).send(existingIdem.body);
    }

    const schema = z.object({
      storeId: z.string().min(1),
      upiApp: z.enum(['GPay', 'PhonePe', 'Paytm', 'UPI_INTENT']).default('GPay'),
      items: z.array(z.object({ barcode: z.string().min(1), qty: z.number().int().min(1).max(99) })).min(1),
      razorpayOrderId: z.string().optional(),
      razorpayPaymentId: z.string().optional(),
      razorpaySignature: z.string().optional()
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid checkout payload' });

    const paymentVerified = Boolean(
      parsed.data.razorpayOrderId &&
      parsed.data.razorpayPaymentId &&
      parsed.data.razorpaySignature &&
      verifyRazorpayPaymentSignature(
        parsed.data.razorpayOrderId,
        parsed.data.razorpayPaymentId,
        parsed.data.razorpaySignature
      )
    );

    if (isRazorpayConfigured() && !isDemoCheckoutAllowed() && !paymentVerified) {
      return reply.code(402).send({ error: 'Verified Razorpay UPI payment signature is required' });
    }

    const store = db.stores.get(parsed.data.storeId);
    if (!store) return reply.code(404).send({ error: 'Store not found' });

    const catalog = db.products.get(store.id) || [];
    const orderItems = [];
    let totalAmount = 0;
    let savingsAmount = 0;
    let gstAmount = 0;

    for (const line of parsed.data.items) {
      const prod = catalog.find((p) => p.barcode === line.barcode);
      if (!prod) return reply.code(404).send({ error: `Barcode ${line.barcode} not found in ${store.name}` });
      if (prod.stock < line.qty) return reply.code(409).send({ error: `Insufficient stock for ${prod.name}` });
      prod.stock -= line.qty;
      totalAmount += prod.price * line.qty;
      savingsAmount += Math.max(0, prod.mrp - prod.price) * line.qty;
      gstAmount += (prod.price * line.qty * prod.gstPct) / (100 + prod.gstPct);
      orderItems.push({ barcode: prod.barcode, name: prod.name, qty: line.qty, price: prod.price, gstPct: prod.gstPct });
    }

    const billNumber = db.nextBillNumber();
    const order: OrderRecord = {
      id: `ord-${Date.now()}`,
      billNumber,
      storeId: store.id,
      storeName: store.name,
      userId: req.authUser!.sub,
      userName: req.authUser!.name,
      status: 'PAID',
      items: orderItems,
      totalAmount,
      gstAmount: Number(gstAmount.toFixed(2)),
      savingsAmount,
      upiApp: paymentVerified ? parsed.data.upiApp : `${parsed.data.upiApp} (Demo)`,
      upiRef: parsed.data.razorpayPaymentId || `DEMO${Date.now().toString().slice(-10)}`,
      exitApprovedAt: null,
      exitGuardId: null,
      idempotencyKey: idemKey,
      createdAt: new Date().toISOString()
    };
    db.orders.set(order.id, order);
    db.addSyncLog(store.id, 'ORDER_SYNC', `Issued ${billNumber} (₹${totalAmount} via ${order.upiApp})`, '200 OK', 28);
    cache.invalidatePrefix(`stores:`);

    const qr = generateRotatingQrToken(billNumber);
    const responseBody = { order, paymentMode: paymentVerified ? 'LIVE' : 'DEMO', qrToken: qr.token, qrExpiresInSec: qr.expiresInSec };
    db.idempotency.set(idemKey, { statusCode: 201, body: responseBody });
    return reply.code(201).send(responseBody);
  });

  // ---------- GUARD VERIFY, APPROVE (ONE-TIME LOCK) & CROSS-STORE FLAGGING ----------
  app.post('/v1/guard/verify-qr', { preHandler: requireAuth(['GUARD', 'SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({ qrToken: z.string().min(1) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'qrToken is required' });

    let billNumber: string | undefined;
    if (parsed.data.qrToken.startsWith('SQ:')) {
      const check = verifyRotatingQrToken(parsed.data.qrToken);
      if (!check.valid) return reply.code(400).send({ error: 'Expired or tampered e-bill QR code' });
      billNumber = check.billNumber;
    } else {
      billNumber = parsed.data.qrToken.trim();
    }

    const order = [...db.orders.values()].find((o) => o.billNumber === billNumber);
    if (!order) return reply.code(404).send({ error: 'E-bill not found' });

    return {
      order: {
        id: order.id,
        billNumber: order.billNumber,
        storeId: order.storeId,
        storeName: order.storeName,
        userName: order.userName,
        status: order.status,
        totalAmount: order.totalAmount,
        items: order.items,
        exitApprovedAt: order.exitApprovedAt
      },
      // DPDP-safe anonymized cross-store trust summary!
      trust: db.getTrustSummary(order.userId)
    };
  });

  app.post('/v1/guard/bills/:orderId/approve', { preHandler: requireAuth(['GUARD']) }, async (req, reply) => {
    const { orderId } = req.params as { orderId: string };
    const order = db.orders.get(orderId);
    if (!order) return reply.code(404).send({ error: 'Order not found' });

    // Strict tenant isolation: DM guard cannot approve VM bill!
    if (req.authUser!.storeId !== order.storeId) {
      return reply.code(403).send({ error: 'Cross-mall forbidden — guard locked to assigned store' });
    }
    if (order.status === 'EXIT_APPROVED') {
      return reply.code(409).send({ error: 'Exit pass already used & locked' });
    }

    order.status = 'EXIT_APPROVED';
    order.exitApprovedAt = new Date().toISOString();
    order.exitGuardId = req.authUser!.displayId || req.authUser!.sub;
    const g = db.guards.get(req.authUser!.sub);
    if (g) g.checksToday += 1;
    db.addSyncLog(order.storeId, 'EXIT_APPROVED', `${order.billNumber} locked by ${order.exitGuardId}`, '200 OK', 15);
    return { ok: true, order };
  });

  app.post('/v1/guard/bills/:orderId/flag', { preHandler: requireAuth(['GUARD']) }, async (req, reply) => {
    const { orderId } = req.params as { orderId: string };
    const schema = z.object({ reason: z.string().min(3), note: z.string().min(3) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Reason and audit note are required' });

    const order = db.orders.get(orderId);
    if (!order) return reply.code(404).send({ error: 'Order not found' });
    if (req.authUser!.storeId !== order.storeId) {
      return reply.code(403).send({ error: 'Cross-mall forbidden — guard locked to assigned store' });
    }

    const store = db.stores.get(order.storeId)!;
    const flagId = db.nextFlagId();
    const flag = {
      id: flagId,
      userId: order.userId,
      userName: order.userName,
      storeId: store.id,
      storeName: store.name,
      orderId: order.id,
      billNumber: order.billNumber,
      guardDisplayId: req.authUser!.displayId || req.authUser!.sub,
      reason: parsed.data.reason,
      note: parsed.data.note,
      appealText: null,
      status: 'ACTIVE' as const,
      createdAt: new Date().toISOString()
    };
    db.flags.set(flagId, flag);
    order.status = 'FLAGGED';
    db.addSyncLog(store.id, 'TRUST_FLAG', `${flagId} attached to ${order.userId}`, 'SYNCED', 19);
    return reply.code(201).send({ flag, trust: db.getTrustSummary(order.userId) });
  });

  app.post('/v1/customer/flags/:flagId/appeal', { preHandler: requireAuth(['CUSTOMER']) }, async (req, reply) => {
    const { flagId } = req.params as { flagId: string };
    const schema = z.object({ appealText: z.string().min(5) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Please explain your appeal' });

    const flag = db.flags.get(flagId);
    if (!flag || flag.userId !== req.authUser!.sub) return reply.code(404).send({ error: 'Flag not found' });
    flag.appealText = parsed.data.appealText;
    flag.status = 'APPEALED';
    return { flag };
  });

  // ---------- MALL BACKEND: SELF-SERVE STORE API ONBOARDING & GUARD MANAGEMENT ----------
  app.post('/v1/mall/stores/test-connection', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      endpoint: z.string().url(),
      apiKey: z.string().optional(),
      fieldMapping: z.object({
        barcode: z.string(),
        name: z.string(),
        price: z.string(),
        mrp: z.string(),
        gstPct: z.string(),
        stock: z.string()
      })
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid API test payload' });
    return testStoreConnection(parsed.data.endpoint, parsed.data.apiKey, parsed.data.fieldMapping);
  });

  app.post('/v1/mall/stores', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      code: z.string().min(2).max(6),
      name: z.string().min(2),
      branch: z.string().min(2),
      category: z.string().min(2),
      adapterMode: z.enum(['REST_V2', 'GRAPHQL', 'CSV_FALLBACK']),
      apiEndpoint: z.string().optional(),
      apiKey: z.string().optional(),
      fieldMapping: z.object({
        barcode: z.string(),
        name: z.string(),
        price: z.string(),
        mrp: z.string(),
        gstPct: z.string(),
        stock: z.string()
      })
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid store payload' });

    const code = parsed.data.code.trim().toUpperCase();
    if ([...db.stores.values()].some((s) => s.code === code)) {
      return reply.code(409).send({ error: `Store code "${code}" is already taken` });
    }
    const store: StoreRecord = {
      id: `store-${code.toLowerCase()}-${Date.now()}`,
      code,
      name: parsed.data.name,
      branch: parsed.data.branch,
      category: parsed.data.category,
      lat: 28.6139,
      lng: 77.209,
      adapterMode: parsed.data.adapterMode,
      apiEndpoint: parsed.data.apiEndpoint,
      apiKeyEncrypted: parsed.data.apiKey ? encryptSecret(parsed.data.apiKey) : undefined,
      fieldMapping: parsed.data.fieldMapping,
      isActive: true,
      commissionPct: 1.5,
      createdAt: new Date().toISOString()
    };
    db.stores.set(store.id, store);
    db.products.set(store.id, []);
    db.addSyncLog(store.id, 'STORE_LIVE', `Connected via ${store.adapterMode}`, '201 LIVE', 25);
    cache.invalidatePrefix('stores:');
    return reply.code(201).send({ store: { ...store, apiKeyEncrypted: undefined } });
  });

  app.post('/v1/mall/:storeId/guards', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Cannot manage guards for another mall' });
    }
    const store = db.stores.get(storeId);
    if (!store) return reply.code(404).send({ error: 'Store not found' });

    const schema = z.object({
      localId: z.string().min(1).max(20),
      fullName: z.string().min(2),
      assignedGate: z.string().min(1),
      shift: z.string().default('Morning'),
      tempPassword: z.string().min(4),
      mustResetPassword: z.boolean().default(true)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid guard payload' });

    const localId = parsed.data.localId.trim().toUpperCase();
    const dup = [...db.guards.values()].some((g) => g.storeId === store.id && g.localId.toUpperCase() === localId);
    if (dup) return reply.code(409).send({ error: `Guard ID "${localId}" already exists inside ${store.code}` });

    const guard: GuardRecord = {
      id: `grd-${store.code.toLowerCase()}-${Date.now()}`,
      storeId: store.id,
      localId,
      displayId: `${store.code}-${localId}`,
      fullName: parsed.data.fullName,
      assignedGate: parsed.data.assignedGate,
      shift: parsed.data.shift,
      passwordHash: await hashPassword(parsed.data.tempPassword),
      mustResetPassword: parsed.data.mustResetPassword,
      isActive: true,
      checksToday: 0
    };
    db.guards.set(guard.id, guard);
    db.addSyncLog(store.id, 'GUARD_CREATED', `Created ${guard.displayId} (${guard.fullName})`, '201 OK', 18);
    return reply.code(201).send({
      guard: { ...guard, passwordHash: undefined }
    });
  });

  app.post('/v1/mall/:storeId/guards/:guardId/reset-password', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId, guardId } = req.params as { storeId: string; guardId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Cannot reset guards for another mall' });
    }
    const guard = db.guards.get(guardId);
    if (!guard || guard.storeId !== storeId) return reply.code(404).send({ error: 'Guard not found' });

    const schema = z.object({ tempPassword: z.string().min(4) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Temp password min 4 chars' });

    guard.passwordHash = await hashPassword(parsed.data.tempPassword);
    guard.mustResetPassword = true;
    db.addSyncLog(storeId, 'ADMIN_PW_RESET', `Temp password issued for ${guard.displayId}`, '200 OK', 16);
    return { ok: true, displayId: guard.displayId, mustResetPassword: true };
  });

  app.post('/v1/mall/flags/:flagId/resolve', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { flagId } = req.params as { flagId: string };
    const schema = z.object({ decision: z.enum(['CLEARED', 'UPHELD']) });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid decision' });

    const flag = db.flags.get(flagId);
    if (!flag) return reply.code(404).send({ error: 'Flag not found' });
    flag.status = parsed.data.decision;
    if (parsed.data.decision === 'CLEARED') {
      const ord = db.orders.get(flag.orderId);
      if (ord) ord.status = 'EXIT_APPROVED';
    }
    return { flag, trust: db.getTrustSummary(flag.userId) };
  });

  // ---------- SUPER-ADMIN: ALL MALLS, CUSTOMERS, ADS BROADCAST & REMOTE APP UPDATES ----------
  app.get('/v1/admin/overview', { preHandler: requireAuth(['SUPER_ADMIN']) }, async () => {
    const totalRevenue = [...db.orders.values()].reduce((s, o) => s + o.totalAmount, 0);
    const adRevenue = [...db.ads.values()].reduce((s, a) => s + Math.round((a.impressions / 1000) * a.cpmRate), 0);
    return {
      storesCount: db.stores.size,
      customersCount: [...db.users.values()].filter((u) => u.role === 'CUSTOMER').length,
      ordersCount: db.orders.size,
      totalRevenue,
      adRevenue,
      openFlagsCount: [...db.flags.values()].filter((f) => f.status === 'ACTIVE' || f.status === 'APPEALED').length
    };
  });

  app.get('/v1/ads/active', async (req) => {
    const { category } = req.query as { category?: string };
    const key = `ads:${category || 'all'}`;
    const hit = cache.get<unknown>(key);
    if (hit) return hit;
    const ads = [...db.ads.values()].filter(
      (a) => a.isActive && (!category || !a.targetCategory || a.targetCategory === category)
    );
    cache.set(key, { ads }, 30);
    return { ads };
  });

  app.post('/v1/admin/ads', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      title: z.string().min(3),
      subtitle: z.string().min(3),
      ctaLabel: z.string().default('View Offer'),
      targetUrl: z.string().url().default('https://skipq.in/offers'),
      targetCategory: z.string().optional(),
      cpmRate: z.number().int().min(10).default(150)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid ad payload' });
    const ad = {
      id: `ad-${Date.now()}`,
      ...parsed.data,
      isActive: true,
      impressions: 0,
      clicks: 0,
      createdAt: new Date().toISOString()
    };
    db.ads.set(ad.id, ad);
    cache.invalidatePrefix('ads:');
    return reply.code(201).send({ ad });
  });

  app.post('/v1/ads/:adId/click', async (req, reply) => {
    const { adId } = req.params as { adId: string };
    const ad = db.ads.get(adId);
    if (!ad) return reply.code(404).send({ error: 'Ad not found' });
    ad.clicks += 1;
    return { ok: true, clicks: ad.clicks };
  });

  // Remote App Update Check (Play Store + Direct Site APK link)
  app.get('/v1/app/release', async (req) => {
    const q = z.object({
      platform: z.enum(['android', 'ios']).default('android'),
      currentVersion: z.string().default('1.0.0')
    }).parse(req.query);

    const active = [...db.releases.values()]
      .filter((r) => r.isActive && r.platform === q.platform)
      .sort((a, b) => b.publishedAt.localeCompare(a.publishedAt))[0];

    if (!active) return { updateAvailable: false };
    const belowMin = compareSemver(q.currentVersion, active.minVer) < 0;
    const belowLatest = compareSemver(q.currentVersion, active.latestVer) < 0;
    return {
      updateAvailable: belowLatest || belowMin,
      forceUpdate: belowMin || (belowLatest && active.updateMode === 'FORCE'),
      release: active
    };
  });

  app.post('/v1/admin/releases', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      platform: z.enum(['android', 'ios']).default('android'),
      latestVer: z.string().regex(/^\d+\.\d+\.\d+$/),
      minVer: z.string().regex(/^\d+\.\d+\.\d+$/),
      updateMode: z.enum(['OPTIONAL', 'FORCE']).default('OPTIONAL'),
      releaseNotes: z.string().min(3),
      playStoreUrl: z.string().url(),
      apkDirectUrl: z.string().url()
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid release payload' });

    for (const r of db.releases.values()) {
      if (r.platform === parsed.data.platform) r.isActive = false;
    }
    const rel = {
      id: `rel-${parsed.data.platform}-${Date.now()}`,
      ...parsed.data,
      isActive: true,
      publishedAt: new Date().toISOString()
    };
    db.releases.set(rel.id, rel);
    return reply.code(201).send({ release: rel });
  });

  // ---------- PAGINATED READ ENDPOINTS FOR LIVE FLUTTER SYNC (#5, #16) ----------
  app.get('/v1/bills', { preHandler: requireAuth(['CUSTOMER', 'GUARD', 'MALL_ADMIN', 'SUPER_ADMIN']) }, async (req) => {
    const q = z.object({
      q: z.string().optional(),
      status: z.enum(['ALL', 'PAID', 'EXIT_APPROVED', 'FLAGGED']).default('ALL'),
      page: z.coerce.number().int().min(1).default(1),
      limit: z.coerce.number().int().min(1).max(100).default(50)
    }).parse(req.query);
    let list = [...db.orders.values()].sort((a, b) => b.createdAt.localeCompare(a.createdAt));
    if (req.authUser!.role === 'CUSTOMER') list = list.filter((o) => o.userId === req.authUser!.sub);
    else if (req.authUser!.role === 'GUARD' || req.authUser!.role === 'MALL_ADMIN') {
      list = list.filter((o) => o.storeId === req.authUser!.storeId);
    }
    if (q.status !== 'ALL') list = list.filter((o) => o.status === q.status);
    if (q.q?.trim()) {
      const needle = q.q.trim().toLowerCase();
      list = list.filter((o) =>
        o.billNumber.toLowerCase().includes(needle) ||
        o.userName.toLowerCase().includes(needle) ||
        o.storeName.toLowerCase().includes(needle) ||
        o.items.some((i) => i.name.toLowerCase().includes(needle))
      );
    }
    const totalRevenue = list.reduce((s, o) => s + o.totalAmount, 0);
    return {
      items: list.slice((q.page - 1) * q.limit, q.page * q.limit),
      page: q.page,
      limit: q.limit,
      total: list.length,
      totalRevenue
    };
  });

  app.get('/v1/mall/:storeId/guards', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Cannot view guards of another mall' });
    }
    const items = [...db.guards.values()]
      .filter((g) => g.storeId === storeId)
      .map((g) => ({ ...g, passwordHash: undefined }));
    return { items, total: items.length };
  });

  app.get('/v1/mall/:storeId/logs', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Cannot view logs of another mall' });
    }
    const q = z.object({ page: z.coerce.number().int().min(1).default(1), limit: z.coerce.number().int().min(1).max(50).default(20) }).parse(req.query);
    const list = db.syncLogs.filter((l) => l.storeId === storeId);
    return { items: list.slice((q.page - 1) * q.limit, q.page * q.limit), page: q.page, limit: q.limit, total: list.length };
  });

  app.get('/v1/mall/flags', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req) => {
    const q = z.object({ page: z.coerce.number().int().min(1).default(1), limit: z.coerce.number().int().min(1).max(50).default(20) }).parse(req.query);
    let list = [...db.flags.values()];
    if (req.authUser!.role === 'MALL_ADMIN') list = list.filter((f) => f.storeId === req.authUser!.storeId);
    return { items: list.slice((q.page - 1) * q.limit, q.page * q.limit), page: q.page, limit: q.limit, total: list.length };
  });

  app.get('/v1/admin/stores', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req) => {
    const q = z.object({ page: z.coerce.number().int().min(1).default(1), limit: z.coerce.number().int().min(1).max(50).default(20) }).parse(req.query);
    const list = [...db.stores.values()].map((s) => ({ ...s, apiKeyEncrypted: undefined, breakerState: getBreakerState(s.id) }));
    return { items: list.slice((q.page - 1) * q.limit, q.page * q.limit), page: q.page, limit: q.limit, total: list.length };
  });

  app.get('/v1/admin/customers', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req) => {
    const q = z.object({ q: z.string().optional(), page: z.coerce.number().int().min(1).default(1), limit: z.coerce.number().int().min(1).max(50).default(20) }).parse(req.query);
    let list = [...db.users.values()].filter((u) => u.role === 'CUSTOMER');
    if (q.q?.trim()) {
      const needle = q.q.trim().toLowerCase();
      list = list.filter((u) => u.name.toLowerCase().includes(needle) || u.email.toLowerCase().includes(needle));
    }
    const items = list.slice((q.page - 1) * q.limit, q.page * q.limit).map((u) => ({
      id: u.id,
      name: u.name,
      email: u.email,
      phone: u.phone,
      isBanned: u.isBanned,
      trust: db.getTrustSummary(u.id)
    }));
    return { items, page: q.page, limit: q.limit, total: list.length };
  });

  // ---------- LIVE REAL-TIME BILL STATUS, CUSTOMER FLAGS & ADMIN/MALL MUTATIONS ----------
  app.get('/v1/customer/bills/:orderId/status', { preHandler: requireAuth(['CUSTOMER', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { orderId } = req.params as { orderId: string };
    const order = db.orders.get(orderId);
    if (!order || (req.authUser!.role === 'CUSTOMER' && order.userId !== req.authUser!.sub)) {
      return reply.code(404).send({ error: 'Bill not found' });
    }
    const qr = generateRotatingQrToken(order.billNumber);
    return {
      order,
      qrToken: qr.token,
      qrExpiresInSec: qr.expiresInSec,
      trust: db.getTrustSummary(order.userId)
    };
  });

  app.get('/v1/customer/flags', { preHandler: requireAuth(['CUSTOMER']) }, async (req) => {
    const items = [...db.flags.values()].filter((f) => f.userId === req.authUser!.sub);
    return { items, trust: db.getTrustSummary(req.authUser!.sub) };
  });

  app.post('/v1/mall/:storeId/products', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Forbidden for another mall' });
    }
    if (!db.stores.has(storeId)) return reply.code(404).send({ error: 'Store not found' });
    const schema = z.object({
      barcode: z.string().min(3),
      name: z.string().min(2),
      category: z.string().default('General'),
      price: z.coerce.number().int().positive(),
      mrp: z.coerce.number().int().positive(),
      gstPct: z.coerce.number().min(0).max(28).default(0),
      stock: z.coerce.number().int().min(0)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid product payload' });
    const list = db.products.get(storeId) || [];
    const idx = list.findIndex((p) => p.barcode === parsed.data.barcode);
    if (idx >= 0) list[idx] = parsed.data;
    else list.unshift(parsed.data);
    db.products.set(storeId, list);
    cache.invalidatePrefix('stores:');
    db.addSyncLog(storeId, 'INVENTORY_UPSERT', `Updated ${parsed.data.name} (${parsed.data.barcode})`, '200 OK', 14);
    return reply.code(201).send({ product: parsed.data });
  });

  app.patch('/v1/mall/:storeId/guards/:guardId/status', { preHandler: requireAuth(['MALL_ADMIN', 'SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId, guardId } = req.params as { storeId: string; guardId: string };
    if (req.authUser!.role === 'MALL_ADMIN' && req.authUser!.storeId !== storeId) {
      return reply.code(403).send({ error: 'Forbidden for another mall' });
    }
    const g = db.guards.get(guardId);
    if (!g || g.storeId !== storeId) return reply.code(404).send({ error: 'Guard not found' });
    const body = z.object({ isActive: z.boolean() }).parse(req.body);
    g.isActive = body.isActive;
    return { guard: { ...g, passwordHash: undefined } };
  });

  app.patch('/v1/admin/stores/:storeId/status', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const { storeId } = req.params as { storeId: string };
    const st = db.stores.get(storeId);
    if (!st) return reply.code(404).send({ error: 'Store not found' });
    const body = z.object({ isActive: z.boolean() }).parse(req.body);
    st.isActive = body.isActive;
    cache.invalidatePrefix('stores:');
    return { store: { ...st, apiKeyEncrypted: undefined } };
  });

  app.patch('/v1/admin/customers/:userId/status', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const { userId } = req.params as { userId: string };
    const u = db.users.get(userId);
    if (!u) return reply.code(404).send({ error: 'Customer not found' });
    const body = z.object({ isBanned: z.boolean() }).parse(req.body);
    u.isBanned = body.isBanned;
    return { user: { id: u.id, name: u.name, isBanned: u.isBanned } };
  });

  app.get('/v1/admin/ads', { preHandler: requireAuth(['SUPER_ADMIN']) }, async () => ({
    items: [...db.ads.values()]
  }));

  app.patch('/v1/admin/ads/:adId/status', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const { adId } = req.params as { adId: string };
    const ad = db.ads.get(adId);
    if (!ad) return reply.code(404).send({ error: 'Ad not found' });
    const body = z.object({ isActive: z.boolean() }).parse(req.body);
    ad.isActive = body.isActive;
    cache.invalidatePrefix('ads:');
    return { ad };
  });

  // ---------- IN-APP ACCOUNT DELETION (Google Play & DPDP Act Mandatory) ----------
  app.delete('/v1/customer/account', { preHandler: requireAuth(['CUSTOMER']) }, async (req, reply) => {
    const userId = req.authUser!.sub;
    const user = db.users.get(userId);
    if (!user) return reply.code(404).send({ error: 'Account not found' });

    // Anonymize historical orders to preserve store GST/audit accounting while removing PII
    for (const ord of db.orders.values()) {
      if (ord.userId === userId) {
        ord.userName = 'Deleted User';
        ord.userId = 'deleted-user';
      }
    }
    db.notifications = db.notifications.filter((n) => n.userId !== userId);
    for (const [k, v] of resetCodes.entries()) {
      if (v.userId === userId) resetCodes.delete(k);
    }
    db.users.delete(userId);
    reply.clearCookie('skipq_session', { path: '/' });
    logger.info({ userId }, 'Customer account deleted & PII anonymized');
    return { ok: true, message: 'Your account and personal data have been permanently deleted.' };
  });

  // ---------- PERSONALIZED BROADCASTS (ZOMATO/SWIGGY STYLE) & AD NETWORK CONFIG ----------
  app.get('/v1/customer/notifications', { preHandler: requireAuth(['CUSTOMER']) }, async (req) => {
    const user = db.users.get(req.authUser!.sub);
    const createdAt = user?.createdAt ?? '';
    const items = db.notifications
      // New users never inherit old broadcasts sent before they signed up!
      .filter((n) => n.userId === req.authUser!.sub || (n.userId === 'ALL' && n.sentAt >= createdAt))
      .map((n) => ({
        ...n,
        title: n.title.replace(/\{\{name\}\}/g, user?.name || 'Shopper'),
        message: n.message.replace(/\{\{name\}\}/g, user?.name || 'Shopper')
      }));
    return { items };
  });

  app.post('/v1/admin/notifications/broadcast', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      targetUserId: z.string().default('ALL'),
      title: z.string().min(2),
      message: z.string().min(3)
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid broadcast payload' });
    const rec = {
      id: `notif-${Date.now()}`,
      userId: parsed.data.targetUserId,
      title: parsed.data.title,
      message: parsed.data.message,
      sentAt: new Date().toISOString()
    };
    db.notifications.unshift(rec);
    const recipientCount = rec.userId === 'ALL'
      ? [...db.users.values()].filter((u) => u.role === 'CUSTOMER').length
      : 1;
    return reply.code(201).send({ notification: rec, recipientCount });
  });

  app.get('/v1/admin/notifications', { preHandler: requireAuth(['SUPER_ADMIN']) }, async () => ({
    items: db.notifications
  }));

  app.get('/v1/ads/config', async () => ({ config: db.adNetworkConfig }));

  app.patch('/v1/admin/ads/config', { preHandler: requireAuth(['SUPER_ADMIN']) }, async (req, reply) => {
    const schema = z.object({
      provider: z.enum(['ADMOB', 'SPONSORED', 'HYBRID']).optional(),
      admobBannerUnitId: z.string().optional(),
      admobInterstitialUnitId: z.string().optional(),
      isEnabled: z.boolean().optional(),
      estimatedMonthlyCpmInr: z.coerce.number().int().min(10).optional()
    });
    const parsed = schema.safeParse(req.body);
    if (!parsed.success) return reply.code(400).send({ error: 'Invalid ad config payload' });
    db.adNetworkConfig = { ...db.adNetworkConfig, ...parsed.data };
    return { config: db.adNetworkConfig };
  });

  return app;
}

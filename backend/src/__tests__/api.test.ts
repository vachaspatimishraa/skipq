import { describe, it, expect, beforeAll, afterAll } from 'vitest';
import { buildServer } from '../server.js';
import { hashPassword, verifyPassword, encryptSecret, decryptSecret } from '../crypto.js';

describe('SkipQ Production-Ready API Integration Tests', () => {
  let app: Awaited<ReturnType<typeof buildServer>>;

  beforeAll(async () => {
    app = await buildServer({ enableRateLimit: false });
  });

  afterAll(async () => {
    await app.close();
  });

  it('hashes passwords with Argon2id and encrypts store API keys with AES-256-GCM', async () => {
    const pwHash = await hashPassword('SkipQ#2026');
    expect(pwHash.startsWith('$argon2id$')).toBe(true);
    expect(await verifyPassword('SkipQ#2026', pwHash)).toBe(true);
    expect(await verifyPassword('wrong', pwHash)).toBe(false);

    const enc = encryptSecret('mall-secret-token-999');
    expect(enc).not.toContain('mall-secret-token-999');
    expect(decryptSecret(enc)).toBe('mall-secret-token-999');
  });

  it('allows conflict-free identical guard IDs (G01) across different malls & isolates RBAC', async () => {
    const dmLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G01', password: 'dm123' }
    });
    expect(dmLogin.statusCode).toBe(200);
    expect(dmLogin.json().guard.displayId).toBe('DM-G01');

    const vmLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'VM', localId: 'G01', password: 'vm123' }
    });
    expect(vmLogin.statusCode).toBe(200);
    expect(vmLogin.json().guard.displayId).toBe('VM-G01');
    const vmToken = vmLogin.json().token as string;

    // Cross-mall RBAC isolation: VM-G01 MUST be blocked from approving DM order
    const forbidden = await app.inject({
      method: 'POST',
      url: '/v1/guard/bills/ord-1041/approve',
      headers: { authorization: `Bearer ${vmToken}` }
    });
    expect(forbidden.statusCode).toBe(403);
  });

  it('forces password reset for temp-password guard and allows self-reset', async () => {
    const login = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G02', password: 'temp123' }
    });
    expect(login.statusCode).toBe(200);
    expect(login.json().guard.mustResetPassword).toBe(true);

    const token = login.json().token as string;
    const reset = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/reset-password',
      headers: { authorization: `Bearer ${token}` },
      payload: { newPassword: 'newStrongPassword!1' }
    });
    expect(reset.statusCode).toBe(200);
    expect(reset.json().mustResetPassword).toBe(false);

    const reLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G02', password: 'newStrongPassword!1' }
    });
    expect(reLogin.statusCode).toBe(200);
    expect(reLogin.json().guard.mustResetPassword).toBe(false);
  });

  it('enforces Idempotency-Key on UPI checkout and prevents double charge / double stock drop', async () => {
    const custLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'rahul@skipq.in', password: 'user123' }
    });
    expect(custLogin.statusCode).toBe(200);
    const custToken = custLogin.json().token as string;

    const first = await app.inject({
      method: 'POST',
      url: '/v1/orders/checkout',
      headers: { authorization: `Bearer ${custToken}`, 'idempotency-key': 'idem-test-001' },
      payload: { storeId: 'store-dm', upiApp: 'GPay', items: [{ barcode: '8901262010016', qty: 2 }] }
    });
    expect(first.statusCode).toBe(201);
    const firstBill = first.json().order.billNumber;
    const qrToken = first.json().qrToken as string;

    const retry = await app.inject({
      method: 'POST',
      url: '/v1/orders/checkout',
      headers: { authorization: `Bearer ${custToken}`, 'idempotency-key': 'idem-test-001' },
      payload: { storeId: 'store-dm', upiApp: 'GPay', items: [{ barcode: '8901262010016', qty: 2 }] }
    });
    expect(retry.statusCode).toBe(201);
    expect(retry.headers['x-idempotent-replay']).toBe('true');
    expect(retry.json().order.billNumber).toBe(firstBill);

    // Guard verifies rotating HMAC QR token -> flags user -> VM guard sees cross-store flag!
    const dmGuard = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G01', password: 'dm123' }
    });
    const dmToken = dmGuard.json().token as string;

    const verifyRes = await app.inject({
      method: 'POST',
      url: '/v1/guard/verify-qr',
      headers: { authorization: `Bearer ${dmToken}` },
      payload: { qrToken }
    });
    expect(verifyRes.statusCode).toBe(200);
    expect(verifyRes.json().trust.activeFlags).toBe(0);

    const flagRes = await app.inject({
      method: 'POST',
      url: `/v1/guard/bills/${first.json().order.id}/flag`,
      headers: { authorization: `Bearer ${dmToken}` },
      payload: { reason: 'Unpaid item found in bag', note: 'Extra snack pack not scanned' }
    });
    expect(flagRes.statusCode).toBe(201);
    expect(flagRes.json().trust.activeFlags).toBe(1);

    // Vishal Mega Mart guard checks same user's QR -> sees global Watchlist (1 flag) without PII leak!
    const vmGuard = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'VM', localId: 'G01', password: 'vm123' }
    });
    const vmVerify = await app.inject({
      method: 'POST',
      url: '/v1/guard/verify-qr',
      headers: { authorization: `Bearer ${vmGuard.json().token}` },
      payload: { qrToken }
    });
    expect(vmVerify.statusCode).toBe(200);
    expect(vmVerify.json().trust.activeFlags).toBe(1);
    expect(vmVerify.json().trust.tier).toBe('WATCHLIST');
  });

  it('supports Super-Admin ad broadcast, remote force-update popup, and Prometheus p95 metrics', async () => {
    const adminLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'founder@skipq.in', password: 'super123' }
    });
    expect(adminLogin.statusCode).toBe(200);
    const adminToken = adminLogin.json().token as string;

    const adRes = await app.inject({
      method: 'POST',
      url: '/v1/admin/ads',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { title: 'Flash Sale 20% Off', subtitle: 'Skip the line today', ctaLabel: 'Shop Now', targetUrl: 'https://skipq.in/flash', cpmRate: 180 }
    });
    expect(adRes.statusCode).toBe(201);

    const relRes = await app.inject({
      method: 'POST',
      url: '/v1/admin/releases',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: {
        platform: 'android',
        latestVer: '2.0.0',
        minVer: '2.0.0',
        updateMode: 'FORCE',
        releaseNotes: 'Critical UPI security bug fix',
        playStoreUrl: 'https://play.google.com/store/apps/details?id=in.skipq.app',
        apkDirectUrl: 'https://skipq.in/downloads/skipq-v2.0.0.apk'
      }
    });
    expect(relRes.statusCode).toBe(201);

    const checkUpdate = await app.inject({
      method: 'GET',
      url: '/v1/app/release?platform=android&currentVersion=1.2.0'
    });
    expect(checkUpdate.statusCode).toBe(200);
    expect(checkUpdate.json().updateAvailable).toBe(true);
    expect(checkUpdate.json().forceUpdate).toBe(true);

    const metrics = await app.inject({ method: 'GET', url: '/metrics' });
    expect(metrics.statusCode).toBe(200);
    expect(metrics.body).toContain('skipq_http_request_duration_ms');
  });

  it('rejects SQL injection style input safely via Zod & returns 401 on unauthenticated admin access', async () => {
    const unauth = await app.inject({ method: 'GET', url: '/v1/admin/overview' });
    expect(unauth.statusCode).toBe(401);

    const sqli = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: "' OR 1=1 --", password: 'x' }
    });
    expect(sqli.statusCode).toBe(400);
  });

  it('returns compressed response when client accepts Brotli (br)', async () => {
    const res = await app.inject({
      method: 'GET',
      url: '/v1/stores/nearby',
      headers: { 'accept-encoding': 'br' }
    });
    expect(res.statusCode).toBe(200);
    expect(res.headers['content-encoding']).toBe('br');
  });

  it('enforces tenant isolation on paginated Mall Admin & Super-Admin read endpoints', async () => {
    const mallLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'admin@dm.skipq.in', password: 'admin123' }
    });
    expect(mallLogin.statusCode).toBe(200);
    const mallToken = mallLogin.json().token as string;

    const dmGuards = await app.inject({
      method: 'GET',
      url: '/v1/mall/store-dm/guards',
      headers: { authorization: `Bearer ${mallToken}` }
    });
    expect(dmGuards.statusCode).toBe(200);
    expect(dmGuards.json().items.length).toBeGreaterThanOrEqual(2);
    expect(dmGuards.json().items[0].passwordHash).toBeUndefined();

    // DM admin cannot read VM guards or Super-Admin customer list!
    const vmGuardsBlocked = await app.inject({
      method: 'GET',
      url: '/v1/mall/store-vm/guards',
      headers: { authorization: `Bearer ${mallToken}` }
    });
    expect(vmGuardsBlocked.statusCode).toBe(403);

    const adminOnlyBlocked = await app.inject({
      method: 'GET',
      url: '/v1/admin/customers',
      headers: { authorization: `Bearer ${mallToken}` }
    });
    expect(adminOnlyBlocked.statusCode).toBe(403);
  });

  it('returns HTTP 429 Too Many Requests when login rate limit is exceeded', async () => {
    const limitedApp = await buildServer({ enableRateLimit: true });
    try {
      let lastStatus = 200;
      for (let i = 0; i < 18; i++) {
        const res = await limitedApp.inject({
          method: 'POST',
          url: '/v1/auth/login',
          payload: { email: 'bad@skipq.in', password: 'wrong' }
        });
        lastStatus = res.statusCode;
        if (lastStatus === 429) break;
      }
      expect(lastStatus).toBe(429);
    } finally {
      await limitedApp.close();
    }
  });

  it('supports customer signup, session /me, geo-distance sorting, and live bill approval polling', async () => {
    const signup = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup',
      payload: { name: 'Asha Verma', email: 'asha@skipq.in', phone: '9876500001', password: 'pass1234' }
    });
    expect(signup.statusCode).toBe(201);
    const token = signup.json().token as string;

    const me = await app.inject({
      method: 'GET',
      url: '/v1/auth/me',
      headers: { authorization: `Bearer ${token}` }
    });
    expect(me.statusCode).toBe(200);
    expect(me.json().user.name).toBe('Asha Verma');

    const nearby = await app.inject({ method: 'GET', url: '/v1/stores/nearby?lat=28.5700&lng=77.3210' });
    expect(nearby.statusCode).toBe(200);
    expect(typeof nearby.json().items[0].distanceKm).toBe('number');

    const checkout = await app.inject({
      method: 'POST',
      url: '/v1/orders/checkout',
      headers: { authorization: `Bearer ${token}`, 'idempotency-key': 'idem-asha-001' },
      payload: { storeId: 'store-dm', upiApp: 'PhonePe', items: [{ barcode: '8901262010016', qty: 1 }] }
    });
    expect(checkout.statusCode).toBe(201);
    const orderId = checkout.json().order.id as string;

    const dmGuard = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G01', password: 'dm123' }
    });
    const approve = await app.inject({
      method: 'POST',
      url: `/v1/guard/bills/${orderId}/approve`,
      headers: { authorization: `Bearer ${dmGuard.json().token}` }
    });
    expect(approve.statusCode).toBe(200);

    const status = await app.inject({
      method: 'GET',
      url: `/v1/customer/bills/${orderId}/status`,
      headers: { authorization: `Bearer ${token}` }
    });
    expect(status.statusCode).toBe(200);
    expect(status.json().order.status).toBe('EXIT_APPROVED');
  });

  it('requires currentPassword on voluntary guard password reset', async () => {
    const dmGuard = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/login',
      payload: { storeCode: 'DM', localId: 'G01', password: 'dm123' }
    });
    const token = dmGuard.json().token as string;

    const missing = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/reset-password',
      headers: { authorization: `Bearer ${token}` },
      payload: { newPassword: 'newPassword1' }
    });
    expect(missing.statusCode).toBe(400);

    const wrong = await app.inject({
      method: 'POST',
      url: '/v1/auth/guard/reset-password',
      headers: { authorization: `Bearer ${token}` },
      payload: { currentPassword: 'wrong', newPassword: 'newPassword1' }
    });
    expect(wrong.statusCode).toBe(401);
  });

  it('delivers personalized {{name}} broadcasts and updates ad network monetization config', async () => {
    const adminLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'founder@skipq.in', password: 'super123' }
    });
    const adminToken = adminLogin.json().token as string;

    const sendAll = await app.inject({
      method: 'POST',
      url: '/v1/admin/notifications/broadcast',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { targetUserId: 'ALL', title: 'Hey {{name}}, save ₹100!', message: 'Flat discount for {{name}} today.' }
    });
    expect(sendAll.statusCode).toBe(201);
    expect(sendAll.json().recipientCount).toBeGreaterThanOrEqual(1);

    const custLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'rahul@skipq.in', password: 'user123' }
    });
    const custNotifs = await app.inject({
      method: 'GET',
      url: '/v1/customer/notifications',
      headers: { authorization: `Bearer ${custLogin.json().token}` }
    });
    expect(custNotifs.statusCode).toBe(200);
    expect(custNotifs.json().items[0].title).toContain('Rahul');

    const patchCfg = await app.inject({
      method: 'PATCH',
      url: '/v1/admin/ads/config',
      headers: { authorization: `Bearer ${adminToken}` },
      payload: { provider: 'ADMOB', isEnabled: true, admobBannerUnitId: 'ca-app-pub-1234/5678', estimatedMonthlyCpmInr: 220 }
    });
    expect(patchCfg.statusCode).toBe(200);
    expect(patchCfg.json().config.provider).toBe('ADMOB');

    const getCfg = await app.inject({ method: 'GET', url: '/v1/ads/config' });
    expect(getCfg.statusCode).toBe(200);
    expect(getCfg.json().config.admobBannerUnitId).toBe('ca-app-pub-1234/5678');
  });

  it('supports searching and status-filtering previous bills for Customer and Mall Admin', async () => {
    const custLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'asha@skipq.in', password: 'pass1234' }
    });
    const custBills = await app.inject({
      method: 'GET',
      url: '/v1/bills?status=EXIT_APPROVED&q=Asha',
      headers: { authorization: `Bearer ${custLogin.json().token}` }
    });
    expect(custBills.statusCode).toBe(200);
    expect(custBills.json().items.length).toBeGreaterThanOrEqual(1);
    expect(custBills.json().totalRevenue).toBeGreaterThan(0);

    const mallLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'admin@dm.skipq.in', password: 'admin123' }
    });
    const mallBills = await app.inject({
      method: 'GET',
      url: '/v1/bills?status=EXIT_APPROVED',
      headers: { authorization: `Bearer ${mallLogin.json().token}` }
    });
    expect(mallBills.statusCode).toBe(200);
    expect(mallBills.json().items.every((b: { storeId: string; status: string }) => b.storeId === 'store-dm' && b.status === 'EXIT_APPROVED')).toBe(true);
  });

  it('supports one-time OTP forgot/reset password flow and blocks code reuse', async () => {
    const reqReset = await app.inject({
      method: 'POST',
      url: '/v1/auth/forgot-password',
      payload: { email: 'rahul@skipq.in' }
    });
    expect(reqReset.statusCode).toBe(200);
    const code = reqReset.json().devCode as string;
    expect(code).toMatch(/^\d{6}$/);

    const badCode = await app.inject({
      method: 'POST',
      url: '/v1/auth/reset-password',
      payload: { email: 'rahul@skipq.in', code: '000000', newPassword: 'newUserPw1' }
    });
    expect(badCode.statusCode).toBe(400);

    const goodReset = await app.inject({
      method: 'POST',
      url: '/v1/auth/reset-password',
      payload: { email: 'rahul@skipq.in', code, newPassword: 'newUserPw1' }
    });
    expect(goodReset.statusCode).toBe(200);

    const reuse = await app.inject({
      method: 'POST',
      url: '/v1/auth/reset-password',
      payload: { email: 'rahul@skipq.in', code, newPassword: 'anotherPw1' }
    });
    expect(reuse.statusCode).toBe(400);

    const loginNew = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'rahul@skipq.in', password: 'newUserPw1' }
    });
    expect(loginNew.statusCode).toBe(200);
  });

  it('creates payment orders, verifies Razorpay webhook signatures, and exposes readiness flags', async () => {
    const ready = await app.inject({ method: 'GET', url: '/readyz' });
    expect(ready.statusCode).toBe(200);
    expect(ready.json().integrations).toBeDefined();

    const cust = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup',
      payload: { name: 'Pay Tester', email: 'pay@skipq.in', phone: '9800000001', password: 'payPassword1' }
    });
    const payOrder = await app.inject({
      method: 'POST',
      url: '/v1/payments/create-order',
      headers: { authorization: `Bearer ${cust.json().token}` },
      payload: { storeId: 'store-dm', items: [{ barcode: '8901262010016', qty: 1 }] }
    });
    expect(payOrder.statusCode).toBe(200);
    expect(payOrder.json().mode).toBe('DEMO');
    expect(payOrder.json().amountPaise).toBeGreaterThan(0);

    const badWebhook = await app.inject({
      method: 'POST',
      url: '/v1/payments/webhook/razorpay',
      headers: { 'x-razorpay-signature': 'bad-signature' },
      payload: { event: 'payment.captured' }
    });
    expect(badWebhook.statusCode).toBe(401);
  });

  it('allows Play Store compliant in-app account deletion and blocks subsequent login', async () => {
    const signup = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup',
      payload: { name: 'Delete Me', email: 'deleteme@skipq.in', phone: '9811111111', password: 'deletePw1' }
    });
    expect(signup.statusCode).toBe(201);
    const token = signup.json().token as string;

    const del = await app.inject({
      method: 'DELETE',
      url: '/v1/customer/account',
      headers: { authorization: `Bearer ${token}` }
    });
    expect(del.statusCode).toBe(200);

    const relogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'deleteme@skipq.in', password: 'deletePw1' }
    });
    expect(relogin.statusCode).toBe(401);
  });

  it('requires email OTP verification before creating a new user and starts with empty data', async () => {
    const reqOtp = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup/request-otp',
      payload: { name: 'Fresh User', email: 'fresh@skipq.in', phone: '9822222222', password: 'freshPassword1' }
    });
    expect(reqOtp.statusCode).toBe(200);
    const code = reqOtp.json().devCode as string;
    expect(code).toMatch(/^\d{6}$/);

    // Account MUST NOT exist yet before verifying OTP!
    const preLogin = await app.inject({
      method: 'POST',
      url: '/v1/auth/login',
      payload: { email: 'fresh@skipq.in', password: 'freshPassword1' }
    });
    expect(preLogin.statusCode).toBe(401);

    const badOtp = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup/verify-otp',
      payload: { email: 'fresh@skipq.in', code: '000000' }
    });
    expect(badOtp.statusCode).toBe(400);

    const verify = await app.inject({
      method: 'POST',
      url: '/v1/auth/signup/verify-otp',
      payload: { email: 'fresh@skipq.in', code }
    });
    expect(verify.statusCode).toBe(201);
    const token = verify.json().token as string;

    const bills = await app.inject({ method: 'GET', url: '/v1/bills', headers: { authorization: `Bearer ${token}` } });
    const flags = await app.inject({ method: 'GET', url: '/v1/customer/flags', headers: { authorization: `Bearer ${token}` } });
    const notifs = await app.inject({ method: 'GET', url: '/v1/customer/notifications', headers: { authorization: `Bearer ${token}` } });
    expect(bills.json().items.length).toBe(0);
    expect(flags.json().items.length).toBe(0);
    expect(notifs.json().items.length).toBe(0);
  });
});

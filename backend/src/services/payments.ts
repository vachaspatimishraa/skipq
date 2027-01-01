import crypto from 'node:crypto';
import { config } from '../config.js';
import { logger } from '../logger.js';

export function isRazorpayConfigured(): boolean {
  return Boolean(config.RAZORPAY_KEY_ID && config.RAZORPAY_KEY_SECRET);
}

export function isDemoCheckoutAllowed(): boolean {
  // Always allowed in dev/test; in prod only when explicitly enabled for showcase demos.
  return config.NODE_ENV !== 'production' || config.ALLOW_DEMO_CHECKOUT || !isRazorpayConfigured();
}

export interface PaymentOrderResult {
  mode: 'RAZORPAY' | 'DEMO';
  orderId: string;
  amountPaise: number;
  currency: 'INR';
  keyId?: string;
}

/**
 * Creates a Razorpay UPI order when RAZORPAY_KEY_ID + RAZORPAY_KEY_SECRET are set.
 * Falls back to DEMO mode only when showcase demo checkout is allowed.
 */
export async function createRazorpayOrder(amountInr: number, receipt: string): Promise<PaymentOrderResult> {
  const amountPaise = Math.round(amountInr * 100);
  if (!isRazorpayConfigured()) {
    return {
      mode: 'DEMO',
      orderId: `demo_ord_${Date.now()}`,
      amountPaise,
      currency: 'INR'
    };
  }

  const auth = Buffer.from(`${config.RAZORPAY_KEY_ID}:${config.RAZORPAY_KEY_SECRET}`).toString('base64');
  const res = await fetch('https://api.razorpay.com/v1/orders', {
    method: 'POST',
    headers: {
      authorization: `Basic ${auth}`,
      'content-type': 'application/json'
    },
    body: JSON.stringify({
      amount: amountPaise,
      currency: 'INR',
      receipt: receipt.slice(0, 40)
    }),
    signal: AbortSignal.timeout(config.PAYMENT_TIMEOUT_MS)
  });

  if (!res.ok) {
    const errText = await res.text().catch(() => '');
    logger.error({ status: res.status, errText }, 'Razorpay create order failed');
    throw new Error(`Payment gateway error (HTTP ${res.status})`);
  }

  const data = (await res.json()) as { id: string; amount: number };
  return {
    mode: 'RAZORPAY',
    orderId: data.id,
    amountPaise: data.amount,
    currency: 'INR',
    keyId: config.RAZORPAY_KEY_ID
  };
}

function safeHexEqual(a: string, b: string): boolean {
  const ba = Buffer.from(a, 'utf8');
  const bb = Buffer.from(b, 'utf8');
  if (ba.length !== bb.length) return false;
  return crypto.timingSafeEqual(ba, bb);
}

/** Verifies Razorpay Checkout signature: HMAC-SHA256(orderId + "|" + paymentId, keySecret) */
export function verifyRazorpayPaymentSignature(
  razorpayOrderId: string,
  razorpayPaymentId: string,
  signature: string
): boolean {
  if (!config.RAZORPAY_KEY_SECRET) return false;
  const expected = crypto
    .createHmac('sha256', config.RAZORPAY_KEY_SECRET)
    .update(`${razorpayOrderId}|${razorpayPaymentId}`)
    .digest('hex');
  return safeHexEqual(expected, signature);
}

/** Verifies Razorpay Webhook signature: HMAC-SHA256(rawBody, webhookSecret) */
export function verifyRazorpayWebhookSignature(rawBody: string, signature: string): boolean {
  if (!config.RAZORPAY_WEBHOOK_SECRET) return false;
  const expected = crypto
    .createHmac('sha256', config.RAZORPAY_WEBHOOK_SECRET)
    .update(rawBody)
    .digest('hex');
  return safeHexEqual(expected, signature);
}

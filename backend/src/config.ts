import 'dotenv/config';
import { z } from 'zod';

const DEFAULT_JWT = 'skipq-dev-jwt-secret-change-in-production-32bytes';
const DEFAULT_COOKIE = 'skipq-dev-cookie-secret-change-in-prod-32bytes';
const DEFAULT_ENC = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
const DEFAULT_QR = 'skipq-dev-qr-hmac-secret-change-in-production';

const envSchema = z.object({
  NODE_ENV: z.enum(['development', 'test', 'production']).default('development'),
  PORT: z.coerce.number().int().positive().default(4000),
  HOST: z.string().default('0.0.0.0'),
  DATABASE_URL: z.string().optional(),
  REDIS_URL: z.string().optional(),
  JWT_SECRET: z.string().min(16).default(DEFAULT_JWT),
  COOKIE_SECRET: z.string().min(16).default(DEFAULT_COOKIE),
  ENCRYPTION_KEY_HEX: z
    .string()
    .regex(/^[0-9a-fA-F]{64}$/)
    .default(DEFAULT_ENC),
  QR_HMAC_SECRET: z.string().min(16).default(DEFAULT_QR),
  ALLOWED_ORIGINS: z.string().default('*'),
  COOKIE_SECURE: z
    .string()
    .optional()
    .transform((v) => v === 'true'),
  STORE_API_TIMEOUT_MS: z.coerce.number().int().positive().default(5000),
  PAYMENT_TIMEOUT_MS: z.coerce.number().int().positive().default(8000),

  // Brevo free transactional email (300 emails/day free)
  BREVO_API_KEY: z.string().optional().transform((v) => v?.trim() || undefined),
  EMAIL_FROM: z.string().optional().transform((v) => {
    const t = v?.trim();
    if (!t) return undefined;
    // Allow "SkipQ <you@example.com>" format as well as plain email
    const match = t.match(/<([^>]+)>/);
    const cleaned = (match ? match[1] : t).replace(/^['"]|['"]$/g, '').trim();
    return cleaned.includes('@') ? cleaned : undefined;
  }),
  EMAIL_FROM_NAME: z.string().default('SkipQ'),

  // Razorpay UPI payments (optional in showcase demo mode)
  RAZORPAY_KEY_ID: z.string().optional().transform((v) => v?.trim() || undefined),
  RAZORPAY_KEY_SECRET: z.string().optional().transform((v) => v?.trim() || undefined),
  RAZORPAY_WEBHOOK_SECRET: z.string().optional().transform((v) => v?.trim() || undefined),
  ALLOW_DEMO_CHECKOUT: z
    .string()
    .optional()
    .transform((v) => v === 'true'),

  // Production bootstrap (avoids shipping weak demo passwords in prod)
  SEED_DEMO_DATA: z
    .string()
    .optional()
    .transform((v) => v === 'true'),
  SUPER_ADMIN_EMAIL: z.string().optional().transform((v) => {
    const t = v?.trim().replace(/^['"]|['"]$/g, '');
    return t && t.includes('@') ? t : undefined;
  }),
  SUPER_ADMIN_PASSWORD: z.string().optional().transform((v) => {
    const t = v?.trim();
    return t && t.length >= 8 ? t : undefined;
  })
});

export const config = envSchema.parse(process.env);

export function assertProductionSafety(): void {
  if (config.NODE_ENV !== 'production') return;

  const problems: string[] = [];
  if (config.JWT_SECRET === DEFAULT_JWT) problems.push('JWT_SECRET must be changed from dev default');
  if (config.COOKIE_SECRET === DEFAULT_COOKIE) problems.push('COOKIE_SECRET must be changed from dev default');
  if (config.ENCRYPTION_KEY_HEX === DEFAULT_ENC) problems.push('ENCRYPTION_KEY_HEX must be changed from dev default');
  if (config.QR_HMAC_SECRET === DEFAULT_QR) problems.push('QR_HMAC_SECRET must be changed from dev default');
  if (!config.DATABASE_URL) problems.push('DATABASE_URL (Neon PostgreSQL) must be set in production');

  if (problems.length > 0) {
    throw new Error(`Production security check failed:\n- ${problems.join('\n- ')}`);
  }
}

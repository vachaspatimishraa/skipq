import { config } from '../config.js';
import { logger } from '../logger.js';

export function isBrevoConfigured(): boolean {
  return Boolean(config.BREVO_API_KEY && config.EMAIL_FROM);
}

/**
 * Sends a 6-digit password reset OTP email via Brevo free REST API.
 * Uses built-in fetch (zero extra dependencies) with a strict 5s timeout.
 */
export async function sendPasswordResetEmail(toEmail: string, toName: string, code: string): Promise<boolean> {
  if (!isBrevoConfigured()) {
    logger.warn({ toEmail }, 'Brevo not configured — skipping real email send');
    return false;
  }

  try {
    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: {
        accept: 'application/json',
        'content-type': 'application/json',
        'api-key': config.BREVO_API_KEY!
      },
      body: JSON.stringify({
        sender: {
          name: config.EMAIL_FROM_NAME,
          email: config.EMAIL_FROM!
        },
        to: [{ email: toEmail, name: toName }],
        subject: `${code} is your SkipQ password reset code`,
        htmlContent: `
          <div style="font-family:system-ui,-apple-system,sans-serif;max-width:480px;margin:0 auto;padding:24px;background:#FAFAF8;border:1px solid #E5E4DE;border-radius:16px">
            <h2 style="color:#005440;margin:0 0 8px">Reset your SkipQ password</h2>
            <p style="color:#3f4944;font-size:14px">Hi ${toName}, use this one-time code within <strong>10 minutes</strong>:</p>
            <div style="font-size:32px;font-weight:800;letter-spacing:8px;color:#005440;background:#d3e7e0;padding:16px;border-radius:12px;text-align:center;margin:18px 0">${code}</div>
            <p style="color:#6B6B66;font-size:12px;margin:0">If you did not request a password reset, you can safely ignore this email.</p>
          </div>
        `,
        textContent: `Hi ${toName}, your SkipQ password reset code is ${code}. It expires in 10 minutes.`
      }),
      signal: AbortSignal.timeout(5000)
    });

    if (!res.ok) {
      const body = await res.text().catch(() => '');
      logger.error({ status: res.status, body }, 'Brevo email API returned error');
      return false;
    }

    logger.info({ toEmail }, 'Password reset OTP email sent via Brevo');
    return true;
  } catch (err) {
    logger.error({ err, toEmail }, 'Failed to send Brevo password reset email');
    return false;
  }
}

/**
 * Sends a 6-digit email verification OTP for new account signup via Brevo REST API.
 */
export async function sendSignupOtpEmail(toEmail: string, toName: string, code: string): Promise<boolean> {
  if (!isBrevoConfigured()) {
    logger.warn({ toEmail }, 'Brevo not configured — skipping signup verification email');
    return false;
  }

  try {
    const res = await fetch('https://api.brevo.com/v3/smtp/email', {
      method: 'POST',
      headers: {
        accept: 'application/json',
        'content-type': 'application/json',
        'api-key': config.BREVO_API_KEY!
      },
      body: JSON.stringify({
        sender: {
          name: config.EMAIL_FROM_NAME,
          email: config.EMAIL_FROM!
        },
        to: [{ email: toEmail, name: toName }],
        subject: `${code} — Verify your SkipQ email`,
        htmlContent: `
          <div style="font-family:system-ui,-apple-system,sans-serif;max-width:480px;margin:0 auto;padding:24px;background:#FAFAF8;border:1px solid #E5E4DE;border-radius:16px">
            <h2 style="color:#005440;margin:0 0 8px">Welcome to SkipQ, ${toName}!</h2>
            <p style="color:#3f4944;font-size:14px">Enter this 6-digit code to verify your email and create your account (valid for <strong>10 minutes</strong>):</p>
            <div style="font-size:32px;font-weight:800;letter-spacing:8px;color:#005440;background:#d3e7e0;padding:16px;border-radius:12px;text-align:center;margin:18px 0">${code}</div>
            <p style="color:#6B6B66;font-size:12px;margin:0">If you did not try to sign up for SkipQ, you can safely ignore this email.</p>
          </div>
        `,
        textContent: `Hi ${toName}, enter ${code} to verify your email and create your SkipQ account. Expires in 10 minutes.`
      }),
      signal: AbortSignal.timeout(5000)
    });

    if (!res.ok) {
      const body = await res.text().catch(() => '');
      logger.error({ status: res.status, body }, 'Brevo signup OTP email returned error');
      return false;
    }

    logger.info({ toEmail }, 'Signup verification OTP email sent via Brevo');
    return true;
  } catch (err) {
    logger.error({ err, toEmail }, 'Failed to send Brevo signup OTP email');
    return false;
  }
}

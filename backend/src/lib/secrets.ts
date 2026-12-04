import { createCipheriv, createDecipheriv, createHash, createHmac, randomBytes, timingSafeEqual } from 'node:crypto';
import { env } from '../config/env';

/** Hex sha256, used to store merchant API keys (never the key itself). */
export const sha256Hex = (value: string): string => createHash('sha256').update(value).digest('hex');

/** Constant-time comparison of two hex digests. */
export function safeEqualHex(a: string, b: string): boolean {
  const x = Buffer.from(a, 'hex');
  const y = Buffer.from(b, 'hex');
  return x.length === y.length && timingSafeEqual(x, y);
}

// Webhook signing secrets must be recoverable (we sign every delivery with them), so they are
// encrypted at rest rather than hashed. The key is derived from a server secret; production
// should move this to a secret manager / KMS (brief §8).
const encryptionKey = (): Buffer => createHash('sha256').update(`surepesa-webhook-secrets:${env.ADMIN_JWT_SECRET}`).digest();

/** AES-256-GCM: returns `iv.tag.ciphertext`, all base64url. */
export function encryptSecret(plain: string): string {
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', encryptionKey(), iv);
  const body = Buffer.concat([cipher.update(plain, 'utf8'), cipher.final()]);
  return [iv, cipher.getAuthTag(), body].map((b) => b.toString('base64url')).join('.');
}

export function decryptSecret(sealed: string): string {
  const [iv, tag, body] = sealed.split('.').map((p) => Buffer.from(p, 'base64url'));
  if (!iv || !tag || !body) throw new Error('Malformed sealed secret');
  const decipher = createDecipheriv('aes-256-gcm', encryptionKey(), iv);
  decipher.setAuthTag(tag);
  return Buffer.concat([decipher.update(body), decipher.final()]).toString('utf8');
}

/** Header name merchants read on outbound webhooks. */
export const WEBHOOK_SIGNATURE_HEADER = 'surepesa-signature';

/**
 * Outbound webhook signature (brief §8): HMAC-SHA256 over `${timestamp}.${rawBody}`.
 * Header format: `t=<unix seconds>,v1=<hex>`. Receivers reject stale timestamps (replay)
 * and dedupe on the event id in the body.
 */
export function signWebhook(secret: string, timestamp: number, rawBody: string): string {
  const v1 = createHmac('sha256', secret).update(`${timestamp}.${rawBody}`).digest('hex');
  return `t=${timestamp},v1=${v1}`;
}

/** Reference verifier, shipped in the developer docs and used by tests. */
export function verifyWebhookSignature(
  secret: string,
  header: string,
  rawBody: string,
  toleranceSeconds = 300,
  nowSeconds = Math.floor(Date.now() / 1000),
): boolean {
  const parts = Object.fromEntries(header.split(',').map((p) => p.split('=', 2) as [string, string]));
  const t = Number(parts.t);
  if (!Number.isInteger(t) || !parts.v1) return false;
  if (Math.abs(nowSeconds - t) > toleranceSeconds) return false;
  const expected = signWebhook(secret, t, rawBody).split('v1=')[1]!;
  return safeEqualHex(expected, parts.v1);
}

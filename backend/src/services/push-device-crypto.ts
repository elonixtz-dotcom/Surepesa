import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';
import { env } from '../config/env';

function keyFor(secret: string, version: string): Buffer {
  return createHash('sha256').update('surepesa-fcm-token-' + version + ':').update(secret).digest();
}

/** Version the key source so adding a dedicated key later never makes existing tokens unreadable. */
export function encryptPushDeviceToken(token: string): string {
  const dedicated = Boolean(env.PUSH_TOKEN_ENCRYPTION_KEY);
  const version = dedicated ? 'v2d' : 'v2a';
  const secret = env.PUSH_TOKEN_ENCRYPTION_KEY ?? env.ADMIN_JWT_SECRET;
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', keyFor(secret, version === 'v2a' ? 'v2' : version), iv);
  const ciphertext = Buffer.concat([cipher.update(token, 'utf8'), cipher.final()]);
  return [version, iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), ciphertext.toString('base64url')].join('.');
}

export function decryptPushDeviceToken(value: string): string {
  const parts = value.split('.');
  const prefix = parts.length === 4 ? parts[0] : 'v1';
  const [ivPart, tagPart, cipherPart] = parts.length === 4 ? parts.slice(1) : parts;
  if (!ivPart || !tagPart || !cipherPart) throw new Error('Invalid encrypted device token');
  // v2 was briefly used with the admin key before key-source versioning was added.
  const version = prefix === 'v2' || prefix === 'v2a' ? 'v2a' : prefix === 'v2d' ? 'v2d' : 'v1';
  const secret = version === 'v2d' ? env.PUSH_TOKEN_ENCRYPTION_KEY : env.ADMIN_JWT_SECRET;
  if (!secret) throw new Error('Push token encryption key is unavailable');
  const decipher = createDecipheriv('aes-256-gcm', keyFor(secret, version === 'v2a' ? 'v2' : version), Buffer.from(ivPart, 'base64url'));
  decipher.setAuthTag(Buffer.from(tagPart, 'base64url'));
  return Buffer.concat([
    decipher.update(Buffer.from(cipherPart, 'base64url')),
    decipher.final(),
  ]).toString('utf8');
}

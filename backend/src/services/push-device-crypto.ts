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
  const iv = Buffer.from(ivPart, 'base64url');
  const tag = Buffer.from(tagPart, 'base64url');
  const ciphertext = Buffer.from(cipherPart, 'base64url');

  const decrypt = (secret: string, version: string): string => {
    const decipher = createDecipheriv('aes-256-gcm', keyFor(secret, version), iv);
    decipher.setAuthTag(tag);
    return Buffer.concat([decipher.update(ciphertext), decipher.final()]).toString('utf8');
  };

  if (prefix === 'v2d') {
    if (!env.PUSH_TOKEN_ENCRYPTION_KEY) throw new Error('Push token encryption key is unavailable');
    return decrypt(env.PUSH_TOKEN_ENCRYPTION_KEY, 'v2d');
  }
  if (prefix === 'v2a') return decrypt(env.ADMIN_JWT_SECRET, 'v2');
  if (prefix === 'v2') {
    // Compatibility with the brief rollout format: v2 may have used either key source.
    try { return decrypt(env.ADMIN_JWT_SECRET, 'v2'); } catch {
      if (!env.PUSH_TOKEN_ENCRYPTION_KEY) throw new Error('Push token encryption key is unavailable');
      return decrypt(env.PUSH_TOKEN_ENCRYPTION_KEY, 'v2');
    }
  }
  if (prefix !== 'v1') throw new Error('Unsupported encrypted device token version');
  return decrypt(env.ADMIN_JWT_SECRET, 'v1');
}

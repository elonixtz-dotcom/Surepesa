import { createCipheriv, createDecipheriv, createHash, randomBytes } from 'node:crypto';
import { env } from '../config/env';

function keyFor(secret: string, version: string): Buffer {
  return createHash('sha256').update('surepesa-fcm-token-' + version + ':').update(secret).digest();
}

/** New registrations use a dedicated key; the legacy key remains readable during rotation. */
export function encryptPushDeviceToken(token: string): string {
  const secret = env.PUSH_TOKEN_ENCRYPTION_KEY ?? env.ADMIN_JWT_SECRET;
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', keyFor(secret, 'v2'), iv);
  const ciphertext = Buffer.concat([cipher.update(token, 'utf8'), cipher.final()]);
  return ['v2', iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), ciphertext.toString('base64url')].join('.');
}

export function decryptPushDeviceToken(value: string): string {
  const parts = value.split('.');
  const versioned = parts[0] === 'v2';
  const [ivPart, tagPart, cipherPart] = versioned ? parts.slice(1) : parts;
  if (!ivPart || !tagPart || !cipherPart) throw new Error('Invalid encrypted device token');
  const secret = versioned
    ? (env.PUSH_TOKEN_ENCRYPTION_KEY ?? env.ADMIN_JWT_SECRET)
    : env.ADMIN_JWT_SECRET;
  const key = keyFor(secret, versioned ? 'v2' : 'v1');
  const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(ivPart, 'base64url'));
  decipher.setAuthTag(Buffer.from(tagPart, 'base64url'));
  return Buffer.concat([
    decipher.update(Buffer.from(cipherPart, 'base64url')),
    decipher.final(),
  ]).toString('utf8');
}

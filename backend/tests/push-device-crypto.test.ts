import { createCipheriv, createHash, randomBytes } from 'node:crypto';
import { describe, expect, it } from 'vitest';
import { env } from '../src/config/env';
import { decryptPushDeviceToken, encryptPushDeviceToken } from '../src/services/push-device-crypto';

function legacyEncrypt(token: string): string {
  const key = createHash('sha256')
    .update('surepesa-fcm-token-v1:')
    .update(env.ADMIN_JWT_SECRET)
    .digest();
  const iv = randomBytes(12);
  const cipher = createCipheriv('aes-256-gcm', key, iv);
  const encrypted = Buffer.concat([cipher.update(token, 'utf8'), cipher.final()]);
  return [iv.toString('base64url'), cipher.getAuthTag().toString('base64url'), encrypted.toString('base64url')].join('.');
}

describe('push device token encryption', () => {
  it('round-trips tokens encrypted with the active key source', () => {
    const token = 'fcm-registration-token-for-surepesa-device-123456789';
    expect(decryptPushDeviceToken(encryptPushDeviceToken(token))).toBe(token);
  });

  it('continues to decrypt legacy v1 tokens during key migration', () => {
    const token = 'legacy-fcm-registration-token-for-existing-device-123456';
    expect(decryptPushDeviceToken(legacyEncrypt(token))).toBe(token);
  });

  it('rejects ciphertext tampering', () => {
    const encrypted = encryptPushDeviceToken('fcm-registration-token-for-tamper-check');
    const parts = encrypted.split('.');
    const index = parts.length - 1;
    const last = parts[index];
    parts[index] = (last?.slice(0, -1) ?? '') + (last?.endsWith('A') ? 'B' : 'A');
    expect(() => decryptPushDeviceToken(parts.join('.'))).toThrow();
  });
});

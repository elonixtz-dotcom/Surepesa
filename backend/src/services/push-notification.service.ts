import { createCipheriv, createDecipheriv, createHash, createSign } from 'node:crypto';
import { prisma } from '../lib/prisma';
import { env } from '../config/env';

const TOKEN_AUDIENCE = 'https://oauth2.googleapis.com/token';
const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
let accessToken: string | undefined;
let accessTokenExpiresAt = 0;

function b64url(value: string): string {
  return Buffer.from(value).toString('base64url');
}

async function googleAccessToken(): Promise<string | null> {
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_CLIENT_EMAIL || !env.FIREBASE_PRIVATE_KEY) return null;
  if (accessToken && Date.now() < accessTokenExpiresAt) return accessToken;
  const now = Math.floor(Date.now() / 1000);
  const header = b64url(JSON.stringify({ alg: 'RS256', typ: 'JWT' }));
  const claims = b64url(JSON.stringify({
    iss: env.FIREBASE_CLIENT_EMAIL,
    scope: FCM_SCOPE,
    aud: TOKEN_AUDIENCE,
    iat: now,
    exp: now + 3600,
  }));
  const unsigned = header + '.' + claims;
  const signer = createSign('RSA-SHA256');
  signer.update(unsigned);
  signer.end();
  const privateKey = env.FIREBASE_PRIVATE_KEY.replace(/\\n/g, '\n');
  const assertion = unsigned + '.' + signer.sign(privateKey).toString('base64url');
  const response = await fetch(TOKEN_AUDIENCE, {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer',
      assertion,
    }),
    signal: AbortSignal.timeout(10_000),
  });
  if (!response.ok) throw new Error('Firebase OAuth token request failed: ' + response.status);
  const result = await response.json() as { access_token?: string; expires_in?: number };
  if (!result.access_token) throw new Error('Firebase OAuth response omitted access token');
  accessToken = result.access_token;
  accessTokenExpiresAt = Date.now() + Math.max(60, (result.expires_in ?? 3600) - 60) * 1000;
  return accessToken;
}

function decryptDeviceToken(value: string): string {
  const [ivPart, tagPart, cipherPart] = value.split('.');
  if (!ivPart || !tagPart || !cipherPart) throw new Error('Invalid encrypted device token');
  const key = createHash('sha256')
    .update('surepesa-fcm-token-v1:')
    .update(process.env.ADMIN_JWT_SECRET ?? '')
    .digest();
  const decipher = createDecipheriv('aes-256-gcm', key, Buffer.from(ivPart, 'base64url'));
  decipher.setAuthTag(Buffer.from(tagPart, 'base64url'));
  return Buffer.concat([
    decipher.update(Buffer.from(cipherPart, 'base64url')),
    decipher.final(),
  ]).toString('utf8');
}

export interface PushDelivery {
  title: string;
  body: string;
  data: Record<string, string>;
  urgent?: boolean;
}

/** Send minimal, non-sensitive FCM payloads. The authenticated API remains authoritative. */
export async function sendPushToUser(userId: string, message: PushDelivery): Promise<{ sent: number; failed: number; configured: boolean }> {
  const credential = await googleAccessToken();
  if (!credential) return { sent: 0, failed: 0, configured: false };
  const devices = await prisma.pushDevice.findMany({ where: { userId, active: true } });
  if (!devices.length) return { sent: 0, failed: 0, configured: true };
  let sent = 0;
  let failed = 0;
  await Promise.all(devices.map(async device => {
    let token: string;
    try {
      token = decryptDeviceToken(device.encryptedToken);
    } catch {
      await prisma.pushDevice.update({ where: { id: device.id }, data: { active: false } }).catch(() => undefined);
      failed++;
      return;
    }
    try {
      const response = await fetch(
        'https://fcm.googleapis.com/v1/projects/' + encodeURIComponent(env.FIREBASE_PROJECT_ID!) + '/messages:send',
        {
          method: 'POST',
          headers: { authorization: 'Bearer ' + credential, 'content-type': 'application/json' },
          body: JSON.stringify({
            message: {
              token,
              notification: { title: message.title, body: message.body },
              data: message.data,
              android: {
                priority: message.urgent ? 'HIGH' : 'NORMAL',
                ttl: message.urgent ? '300s' : '3600s',
                notification: { priority: message.urgent ? 'PRIORITY_HIGH' : 'PRIORITY_DEFAULT' },
              },
              apns: {
                headers: { 'apns-priority': message.urgent ? '10' : '5', 'apns-push-type': 'alert' },
                payload: { aps: { sound: 'default' } },
              },
            },
          }),
          signal: AbortSignal.timeout(10_000),
        },
      );
      if (response.ok) {
        sent++;
        await prisma.pushDevice.update({ where: { id: device.id }, data: { lastSeenAt: new Date() } });
        return;
      }
      const body = await response.json().catch(() => ({})) as {
        error?: { status?: string; details?: Array<{ errorCode?: string }> };
      };
      const unregistered = body.error?.status === 'UNREGISTERED' ||
        body.error?.details?.some(d => d.errorCode === 'UNREGISTERED') === true;
      if (unregistered) {
        await prisma.pushDevice.update({ where: { id: device.id }, data: { active: false } });
      }
      failed++;
    } catch {
      // Transient delivery errors must not roll back the business operation.
      failed++;
    }
  }));
  return { sent, failed, configured: true };
}

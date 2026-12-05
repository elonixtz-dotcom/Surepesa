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

/** Process the durable per-device outbox. Delivery is at-least-once; the notification
 * carries an opaque session reference and never authorizes a payment.
 */
export async function deliverDuePushNotifications(limit = 100): Promise<{ checked: number; sent: number; retried: number; dead: number; errors: number }> {
  const summary = { checked: 0, sent: 0, retried: 0, dead: 0, errors: 0 };
  const now = new Date();
  const jobs = await prisma.pushNotificationDelivery.findMany({
    where: {
      OR: [
        { status: { in: ['PENDING', 'RETRY'] }, nextAttemptAt: { lte: now } },
        { status: 'SENDING', updatedAt: { lte: new Date(now.getTime() - 60_000) } },
      ],
    },
    orderBy: [{ nextAttemptAt: 'asc' }, { createdAt: 'asc' }],
    take: Math.max(1, Math.min(limit, 500)),
    include: { device: true, notification: true },
  });
  for (const job of jobs) {
    summary.checked++;
    try {
      const claimed = await prisma.pushNotificationDelivery.updateMany({
        where: { id: job.id, status: job.status, updatedAt: job.updatedAt },
        data: { status: 'SENDING', attempts: { increment: 1 } },
      });
      if (claimed.count !== 1) continue;
      if (!job.device.active) {
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: { status: 'DEAD', lastError: 'Device inactive' } });
        summary.dead++;
        continue;
      }
      const credential = await googleAccessToken();
      if (!credential) {
        const delay = Math.min(3600, 30 * 2 ** Math.min(job.attempts, 7));
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
          status: job.attempts >= 8 ? 'DEAD' : 'RETRY',
          nextAttemptAt: new Date(Date.now() + delay * 1000),
          lastError: 'Firebase credentials not configured',
        } });
        if (job.attempts >= 8) summary.dead++; else summary.retried++;
        continue;
      }
      const token = decryptDeviceToken(job.device.encryptedToken);
      const data = job.notification.data && typeof job.notification.data === 'object'
        ? Object.fromEntries(Object.entries(job.notification.data as Record<string, unknown>)
            .filter(([, v]) => typeof v === 'string' || typeof v === 'number' || typeof v === 'boolean')
            .map(([k, v]) => [k, String(v)]))
        : {};
      const response = await fetch(
        'https://fcm.googleapis.com/v1/projects/' + encodeURIComponent(env.FIREBASE_PROJECT_ID!) + '/messages:send',
        {
          method: 'POST',
          headers: { authorization: 'Bearer ' + credential, 'content-type': 'application/json' },
          body: JSON.stringify({ message: {
            token,
            notification: { title: job.notification.title, body: job.notification.body },
            data,
            android: { priority: data.mode === 'LIVE' ? 'HIGH' : 'NORMAL', ttl: data.mode === 'LIVE' ? '300s' : '3600s' },
            apns: { headers: { 'apns-priority': data.mode === 'LIVE' ? '10' : '5', 'apns-push-type': 'alert' }, payload: { aps: { sound: 'default' } } },
          } }),
          signal: AbortSignal.timeout(10_000),
        },
      );
      if (response.ok) {
        await prisma.$transaction([
          prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: { status: 'SENT', sentAt: new Date(), lastError: null } }),
          prisma.pushDevice.update({ where: { id: job.deviceId }, data: { lastSeenAt: new Date() } }),
        ]);
        summary.sent++;
        continue;
      }
      const body = await response.json().catch(() => ({})) as { error?: { status?: string; message?: string; details?: Array<{ errorCode?: string }> } };
      const invalid = body.error?.status === 'UNREGISTERED' || body.error?.details?.some(d => d.errorCode === 'UNREGISTERED');
      if (invalid) await prisma.pushDevice.update({ where: { id: job.deviceId }, data: { active: false } });
      const permanent = invalid || body.error?.status === 'INVALID_ARGUMENT';
      const attempts = job.attempts + 1;
      const delay = Math.min(3600, 30 * 2 ** Math.min(attempts, 7));
      await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
        status: permanent || attempts >= 8 ? 'DEAD' : 'RETRY',
        nextAttemptAt: new Date(Date.now() + delay * 1000),
        lastError: (body.error?.status ?? 'FCM_ERROR').slice(0, 120),
      } });
      if (permanent || attempts >= 8) summary.dead++; else summary.retried++;
    } catch (err) {
      const attempts = job.attempts + 1;
      const delay = Math.min(3600, 30 * 2 ** Math.min(attempts, 7));
      await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
        status: attempts >= 8 ? 'DEAD' : 'RETRY',
        nextAttemptAt: new Date(Date.now() + delay * 1000),
        lastError: 'DELIVERY_ERROR',
      } }).catch(() => undefined);
      if (attempts >= 8) summary.dead++; else summary.retried++;
      summary.errors++;
    }
  }
  return summary;
}

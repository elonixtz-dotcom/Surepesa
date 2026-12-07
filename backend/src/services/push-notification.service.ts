import { createSign } from 'node:crypto';
import { decryptPushDeviceToken } from './push-device-crypto';
import { prisma } from '../lib/prisma';
import { env } from '../config/env';

const TOKEN_AUDIENCE = 'https://oauth2.googleapis.com/token';
const FCM_SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
let accessToken: string | undefined;
let accessTokenExpiresAt = 0;

function b64url(value: string): string {
  return Buffer.from(value).toString('base64url');
}

async function googleAccessToken(timeoutMs = 10_000): Promise<string | null> {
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
    signal: AbortSignal.timeout(timeoutMs),
  });
  if (!response.ok) throw new Error('Firebase OAuth token request failed: ' + response.status);
  const result = await response.json() as { access_token?: string; expires_in?: number };
  if (!result.access_token) throw new Error('Firebase OAuth response omitted access token');
  accessToken = result.access_token;
  accessTokenExpiresAt = Date.now() + Math.max(60, (result.expires_in ?? 3600) - 60) * 1000;
  return accessToken;
}


/** Process the durable per-device outbox. Delivery is at-least-once; the notification
 * carries an opaque session reference and never authorizes a payment.
 */
export async function deliverDuePushNotifications(limit = 100, sessionId?: string, timeoutMs = 10_000): Promise<{ checked: number; sent: number; retried: number; dead: number; errors: number }> {
  const summary = { checked: 0, sent: 0, retried: 0, dead: 0, errors: 0 };
  // Do not consume retry attempts until the Firebase project and service account are configured.
  if (!env.FIREBASE_PROJECT_ID || !env.FIREBASE_CLIENT_EMAIL || !env.FIREBASE_PRIVATE_KEY) return summary;
  const now = new Date();
  const jobs = await prisma.pushNotificationDelivery.findMany({
    where: {
      ...(sessionId ? { notification: { data: { path: ['pushBillSessionId'], equals: sessionId } } } : {}),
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
      if (!job.device.active || job.device.userId !== job.notification.userId) {
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
          status: 'DEAD',
          lastError: !job.device.active ? 'Device inactive' : 'Notification account does not match device owner',
        } });
        summary.dead++;
        continue;
      }
      // Initial PushBill alerts are only useful while the payer has an open request.
      const metadata = job.notification.data && typeof job.notification.data === 'object'
        ? job.notification.data as Record<string, unknown> : {};
      const requestId = metadata.pushBillSessionId;
      if (typeof requestId !== 'string' || !/^[0-9a-f-]{36}$/i.test(requestId)) {
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
          status: 'DEAD', lastError: 'Missing payment request reference',
        } });
        summary.dead++;
        continue;
      }
      const session = await prisma.pushBillSession.findUnique({
        where: { id: requestId }, select: { state: true, payerId: true, expiresAt: true },
      });
      if (!session || session.payerId !== job.notification.userId ||
          session.state !== 'PAYER_NOTIFIED' || session.expiresAt.getTime() <= Date.now()) {
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
          status: 'DEAD', lastError: 'Payment request no longer awaiting notification',
        } });
        summary.dead++;
        continue;
      }
      const credential = await googleAccessToken(timeoutMs);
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
      const token = decryptPushDeviceToken(job.device.encryptedToken);
      const rawData = job.notification.data && typeof job.notification.data === 'object'
        ? job.notification.data as Record<string, unknown> : {};
      // Strict allowlist: never forward arbitrary notification metadata to device lock screens.
      const data = Object.fromEntries(['type', 'pushBillSessionId', 'reference', 'mode']
        .filter(key => typeof rawData[key] === 'string')
        .map(key => [key, String(rawData[key])]));
      // Re-read ownership immediately before sending, in case a browser changed accounts.
      const currentDevice = await prisma.pushDevice.findUnique({ where: { id: job.deviceId } });
      if (!currentDevice || !currentDevice.active || currentDevice.userId !== job.notification.userId ||
          currentDevice.encryptedToken !== job.device.encryptedToken) {
        await prisma.pushNotificationDelivery.updateMany({ where: { id: job.id, status: 'SENDING' }, data: {
          status: 'DEAD', lastError: 'Device registration changed',
        } });
        summary.dead++;
        continue;
      }
      const ttlSeconds = Math.max(0, Math.min(data.mode === 'LIVE' ? 300 : 3600,
        Math.floor((session.expiresAt.getTime() - Date.now()) / 1000)));
      if (ttlSeconds === 0) {
        await prisma.pushNotificationDelivery.update({ where: { id: job.id }, data: {
          status: 'DEAD', lastError: 'Payment request expired',
        } });
        summary.dead++;
        continue;
      }
      const response = await fetch(
        'https://fcm.googleapis.com/v1/projects/' + encodeURIComponent(env.FIREBASE_PROJECT_ID!) + '/messages:send',
        {
          method: 'POST',
          headers: { authorization: 'Bearer ' + credential, 'content-type': 'application/json' },
          body: JSON.stringify({ message: {
            token,
            notification: {
              title: data.mode === 'LIVE' ? 'Incoming Live PushBill' : 'New payment request',
              body: 'Open SurePesa to securely review your request.',
            },
            data,
            android: { priority: data.mode === 'LIVE' ? 'HIGH' : 'NORMAL', ttl: ttlSeconds + 's' },
            webpush: {
              headers: { TTL: String(ttlSeconds), Urgency: data.mode === 'LIVE' ? 'high' : 'normal' },
              fcm_options: { link: 'https://surepesa-app.vercel.app/' },
            },
            apns: { headers: { 'apns-priority': data.mode === 'LIVE' ? '10' : '5', 'apns-push-type': 'alert' }, payload: { aps: { sound: 'default' } } },
          } }),
          signal: AbortSignal.timeout(timeoutMs),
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

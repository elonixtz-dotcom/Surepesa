import { timingSafeEqual } from 'node:crypto';
import { Router } from 'express';
import { env } from '../config/env';
import { syncRails } from '../services/rail-sync.service';
import { expireOverdueSessions } from '../modules/pushbill/pushbill.service';
import { expireOverdueCases } from '../modules/escrow/escrow.service';
import { expireOverdueQuotes } from '../modules/borderless/borderless.service';
import { deliverDueWebhooks, sweepIntents } from '../modules/gateway/gateway.service';
import { sendBillReminders } from '../modules/bills/bills.service';
import { deliverDuePushNotifications } from '../services/push-notification.service';
import { expireStaleRotations, sendRotationReminders } from '../modules/circles/circles-rotation.service';

/**
 * Scheduled jobs, for hosts without a long-running process (Vercel Cron, or any external
 * scheduler). Vercel Cron calls with `Authorization: Bearer $CRON_SECRET`.
 */
export const cronRouter = Router();

function authorised(header: string | undefined): boolean {
  if (!env.CRON_SECRET || !header) return false;
  const given = Buffer.from(header);
  const expected = Buffer.from(`Bearer ${env.CRON_SECRET}`);
  return given.length === expected.length && timingSafeEqual(given, expected);
}

cronRouter.get('/rail-sync', async (req, res) => {
  if (!env.CRON_SECRET) {
    res.status(503).json({ error: { code: 'CRON_DISABLED', message: 'Set CRON_SECRET to enable scheduled jobs' } });
    return;
  }
  if (!authorised(req.header('authorization'))) {
    res.status(401).json({ error: { code: 'UNAUTHORIZED', message: 'Bad cron credentials' } });
    return;
  }
  res.json(await syncRails(200));
});

/** Expiry sweeps: PushBill sessions, escrow funding deadlines, FX quotes, unagreed Circle rotations. */
cronRouter.get('/sweep-expiry', async (req, res) => {
  if (!env.CRON_SECRET) {
    res.status(503).json({ error: { code: 'CRON_DISABLED', message: 'Set CRON_SECRET to enable scheduled jobs' } });
    return;
  }
  if (!authorised(req.header('authorization'))) {
    res.status(401).json({ error: { code: 'UNAUTHORIZED', message: 'Bad cron credentials' } });
    return;
  }
  const [pushBills, escrowCases, fxQuotes, paymentIntents, circleRotations] = await Promise.all([
    expireOverdueSessions(),
    expireOverdueCases(),
    expireOverdueQuotes(),
    sweepIntents(),
    expireStaleRotations(),
  ]);
  res.json({ pushBills, escrowCases, fxQuotes, paymentIntents, circleRotations });
});

/** V2: deliver merchant webhooks (outbox), send saved-bill and Circle rotation reminders. */
cronRouter.get('/deliver', async (req, res) => {
  if (!env.CRON_SECRET) {
    res.status(503).json({ error: { code: 'CRON_DISABLED', message: 'Set CRON_SECRET to enable scheduled jobs' } });
    return;
  }
  if (!authorised(req.header('authorization'))) {
    res.status(401).json({ error: { code: 'UNAUTHORIZED', message: 'Bad cron credentials' } });
    return;
  }
  // Rotation reminders are queued before the push delivery runs, so they go out in the same call.
  const rotationReminders = await sendRotationReminders();
  const [webhooks, billReminders, push] = await Promise.all([deliverDueWebhooks(200), sendBillReminders(), deliverDuePushNotifications(100)]);
  res.json({ webhooks, billReminders, rotationReminders, push });
});

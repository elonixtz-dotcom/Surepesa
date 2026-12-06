import { env } from './config/env';
import { createApp } from './app';
import { prisma } from './lib/prisma';
import { syncRails } from './services/rail-sync.service';
import { sweepPushBillPayments } from './modules/pushbill/pushbill.service';
import { deliverDuePushNotifications } from './services/push-notification.service';
import { deliverDueWebhooks, sweepIntents } from './modules/gateway/gateway.service';

const server = createApp().listen(env.PORT, () => {
  console.log(`SurePesa API listening on http://localhost:${env.PORT} (${env.NODE_ENV})`);
});

// Ask rails about deposits/withdrawals without a final answer (callbacks get lost).
// One pass at a time; several API instances are safe because each row is claimed first.
let railSyncRunning = false;
const railSyncTimer =
  env.RAIL_SYNC_INTERVAL_MS > 0
    ? setInterval(async () => {
        if (railSyncRunning) return;
        railSyncRunning = true;
        try {
          const s = await syncRails();
          if (s.checked) console.log(`rail-sync: checked ${s.checked}, settled ${s.applied}, waiting ${s.waiting}, escalated ${s.escalated}, errors ${s.errors}`);
          // Isolate PushBill maintenance failures from the existing gateway worker.
          try {
            const p = await sweepPushBillPayments();
            if (p.checked) console.log('pushbill-reconciliation:', JSON.stringify(p));
          } catch (err) {
            console.error('pushbill reconciliation pass failed', err);
          }
          // Deliver queued mobile push notifications independently of payment processing.
          try {
            const n = await deliverDuePushNotifications();
            if (n.checked) console.log('push-notifications:', JSON.stringify(n));
          } catch (err) {
            console.error('push notification pass failed', err);
          }
          // V2 gateway: settle intents whose rail answered, expire unpaid ones, deliver webhooks.
          const i = await sweepIntents();
          const w = await deliverDueWebhooks();
          if (i.expired || i.settled || w.delivered || w.retried || w.dead) {
            console.log(`gateway: intents expired ${i.expired}, settled ${i.settled}; webhooks delivered ${w.delivered}, retried ${w.retried}, dead ${w.dead}`);
          }
        } catch (err) {
          console.error('rail-sync pass failed', err);
        } finally {
          railSyncRunning = false;
        }
      }, env.RAIL_SYNC_INTERVAL_MS)
    : undefined;

async function shutdown(signal: string) {
  console.log(`${signal} received, shutting down`);
  if (railSyncTimer) clearInterval(railSyncTimer);
  server.close(async () => {
    await prisma.$disconnect();
    process.exit(0);
  });
}
process.on('SIGINT', () => void shutdown('SIGINT'));
process.on('SIGTERM', () => void shutdown('SIGTERM'));

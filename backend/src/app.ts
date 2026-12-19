import express from 'express';
import cors from 'cors';
import helmet from 'helmet';
import { env } from './config/env';
import { jsonReplacer } from './lib/json';
import { errorHandler, notFound } from './middleware/error-handler';
import { healthRouter } from './routes/health.routes';
import { meRouter } from './routes/me.routes';
import { kycRouter } from './routes/kyc.routes';
import { adminRouter } from './admin/router';
import { providerCallbacksRouter } from './routes/provider-callbacks.routes';
import { paymentsRouter } from './routes/payments.routes';
import { qrRouter } from './routes/qr.routes';
import { merchantRouter } from './routes/merchant.routes';
import { cardsRouter } from './routes/cards.routes';
import { cronRouter } from './routes/cron.routes';
import { authProxyRouter } from './routes/auth-proxy.routes';
import { voiceWebhooksRouter } from './routes/voice-webhooks.routes';
import { cardWebhooksRouter } from './routes/card-webhooks.routes';
import { onlineServicesRouter } from './routes/online-services.routes';
import { pushBillRouter } from './modules/pushbill/pushbill.routes';
import { circlesRouter } from './modules/circles/circles.routes';
import { escrowRouter } from './modules/escrow/escrow.routes';
import { borderlessRouter } from './modules/borderless/borderless.routes';
import { billsRouter } from './modules/bills/bills.routes';
import { businessRouter } from './modules/gateway/business.routes';
import { gatewayApiRouter } from './modules/gateway/gateway-api.routes';
import { checkoutRouter } from './modules/gateway/checkout.routes';
import { hostedCheckoutRouter } from './modules/gateway/checkout.page';
import { ussdRouter } from './modules/ussd/ussd.routes';
import { posRouter } from './modules/pos/pos.routes';
import { dinerPublicRouter, dinerStaffRouter } from './modules/diner/diner.routes';
import { dinerPageRouter } from './modules/diner/diner.page';

export function createApp() {
  const app = express();

  app.disable('x-powered-by');
  app.set('trust proxy', 1);
  app.set('json replacer', jsonReplacer);

  app.use(helmet());
  app.use(cors({ origin: env.CORS_ORIGINS.length ? env.CORS_ORIGINS : false }));
  // Provider callbacks need the raw body for signature checks: mount before the JSON parser.
  app.use('/v1/providers', providerCallbacksRouter);
  // Voice-carrier events likewise need the raw body (PushBill call state).
  app.use('/v1/webhooks/voice', voiceWebhooksRouter);
  // Card-issuer events (authorisations, reversals, refunds) need the raw body too.
  if (env.FEATURE_CARDS === 'true') app.use('/v1/webhooks/cards', cardWebhooksRouter);
  // Neon Auth for the web portals, before the JSON parser so bodies pass through untouched.
  app.use('/auth', authProxyRouter);
  app.use(express.json({ limit: '100kb' }));

  app.use('/health', healthRouter);
  app.use('/api/cron', cronRouter);
  app.use('/v1/me', meRouter);
  app.use('/v1/kyc', kycRouter);
  app.use('/v1/merchants', qrRouter); // static QR is public: must come before paymentsRouter's auth
  app.use('/v1/merchant', merchantRouter);
  if (env.FEATURE_CARDS === 'true') {
    app.use('/v1/cards', cardsRouter);
    app.use('/v1/online-services', onlineServicesRouter);
  }
  app.use('/v1/pushbills', pushBillRouter);
  app.use('/v1/circles', circlesRouter);
  if (env.FEATURE_ESCROW === 'true') app.use('/v1/escrow', escrowRouter);
  if (env.FEATURE_BORDERLESS === 'true') app.use('/v1/borderless', borderlessRouter);
  // MVP V2.0: bills, merchant workspace, online gateway, hosted checkout and USSD.
  app.use('/v1/bills', billsRouter);
  app.use('/v1/business', dinerStaffRouter); // restaurant menu, tables and orders (before businessRouter)
  app.use('/v1/business', businessRouter);
  app.use('/v1/pos', posRouter);
  app.use('/v1/gateway', gatewayApiRouter); // merchant server-to-server API (API keys)
  app.use('/v1/checkout', checkoutRouter); // public hosted checkout for external payers
  app.use('/checkout', hostedCheckoutRouter); // the hosted checkout pages that CHECKOUT_BASE_URL links to
  app.use('/v1/diner', dinerPublicRouter); // public: table menu, guest orders and bills
  app.use('/diner', dinerPageRouter); // the table-QR and order pages guests open
  app.use('/v1/ussd', ussdRouter);
  app.use('/v1', paymentsRouter);
  app.use('/admin/v1', adminRouter);

  app.use(notFound);
  app.use(errorHandler);
  return app;
}

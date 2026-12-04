import { NextFunction, Request, Response, Router } from 'express';
import { MerchantApiKey } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { toMinorUnits } from '../../lib/money';
import { minorUnitsOf } from '../../services/receipt.service';
import { API_SCOPES, authenticateApiKey, cancelIntent, createIntent, presentIntent, refreshIntent } from './gateway.service';

/**
 * Merchant server-to-server API (sandbox): /v1/gateway
 * Authorization: Bearer spk_test_<prefix>.<secret>  — scoped, tenant-bound keys that never
 * inherit a human's privileges (brief §5A).
 *
 *   POST /payment_intents            payment_intents:write  (Idempotency-Key recommended)
 *   GET  /payment_intents            payment_intents:read
 *   GET  /payment_intents/:id        payment_intents:read
 *   POST /payment_intents/:id/cancel payment_intents:write
 */
export const gatewayApiRouter = Router();

declare global {
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Express {
    interface Request {
      apiKey?: MerchantApiKey;
    }
  }
}

const scope = (s: (typeof API_SCOPES)[number]) => async (req: Request, _res: Response, next: NextFunction) => {
  try {
    req.apiKey = await authenticateApiKey(req.header('authorization'), s);
    next();
  } catch (err) {
    next(err);
  }
};

async function ownIntent(req: Request) {
  const intent = await prisma.paymentIntent.findUnique({ where: { id: z.string().uuid().parse(req.params.id) } });
  // Tenant isolation: another merchant's intent is indistinguishable from a missing one.
  if (!intent || intent.businessId !== req.apiKey!.businessId) throw new AppError('INTENT_NOT_FOUND', 'Payment intent not found', 404);
  return intent;
}

gatewayApiRouter.post('/payment_intents', scope('payment_intents:write'), async (req, res) => {
  const input = z
    .object({
      amount: z.string().trim().min(1).max(20), // major units, e.g. "25000"
      currency: z.literal('TZS').default('TZS'),
      description: z.string().trim().max(140).optional(),
      merchantReference: z.string().trim().max(64).optional(),
      expiresInMinutes: z.number().int().min(1).max(10080).optional(),
      metadata: z.record(z.string().max(200)).optional(),
    })
    .parse(req.body);
  const amount = toMinorUnits(input.amount, await minorUnitsOf(input.currency));
  const intent = await createIntent({
    businessId: req.apiKey!.businessId,
    amount,
    description: input.description,
    merchantReference: input.merchantReference,
    channel: 'API',
    apiKeyId: req.apiKey!.id,
    idempotencyKey: req.header('idempotency-key') ?? undefined,
    expiresInMinutes: input.expiresInMinutes,
    metadata: input.metadata,
  });
  res.status(201).json(await presentIntent(intent));
});

gatewayApiRouter.get('/payment_intents', scope('payment_intents:read'), async (req, res) => {
  const { limit } = z.object({ limit: z.coerce.number().int().min(1).max(100).default(20) }).parse(req.query);
  const intents = await prisma.paymentIntent.findMany({ where: { businessId: req.apiKey!.businessId }, orderBy: { createdAt: 'desc' }, take: limit });
  res.json({ data: await Promise.all(intents.map(async (i) => presentIntent(await refreshIntent(i)))) });
});

gatewayApiRouter.get('/payment_intents/:id', scope('payment_intents:read'), async (req, res) => {
  res.json(await presentIntent(await refreshIntent(await ownIntent(req))));
});

gatewayApiRouter.post('/payment_intents/:id/cancel', scope('payment_intents:write'), async (req, res) => {
  res.json(await presentIntent(await cancelIntent((await ownIntent(req)).id)));
});

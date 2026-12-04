import { Router } from 'express';
import { z } from 'zod';
import { fromMinorUnits, toMinorUnits } from '../../lib/money';
import { requireAuth } from '../../middleware/auth';
import { maskPhone, minorUnitsOf } from '../../services/receipt.service';
import { loadIntentByToken, loadPaymentLink, openPaymentLink, payIntentWithMobileMoney, payIntentWithWallet } from './gateway.service';

/**
 * Hosted checkout API (public): /v1/checkout
 *
 * External payers need no SurePesa account (brief §1). They see the verified merchant
 * identity, the amount and the status; they never see merchant data beyond that.
 *
 *   GET  /links/:token                 payment link summary
 *   POST /links/:token                 open a link -> a fresh checkout token
 *   GET  /:token                       checkout summary + status
 *   POST /:token/mobile-money          external payer (simulated collection)
 *   POST /:token/wallet                signed-in SurePesa payer, PIN required
 */
export const checkoutRouter = Router();

const phone = z.string().regex(/^\+255[67]\d{8}$/, 'Use the format +2557XXXXXXXX');
const pin = z.string().regex(/^\d{4,6}$/, 'Enter your 4 to 6 digit PIN');

async function summary(token: string) {
  const intent = await loadIntentByToken(token);
  const units = await minorUnitsOf(intent.currencyCode);
  return {
    reference: intent.reference,
    status: intent.status,
    merchant: { name: intent.business.tradingName, merchantCode: intent.business.merchantCode, verified: intent.business.kycStatus === 'APPROVED' },
    amount: fromMinorUnits(intent.amount, units),
    currency: intent.currencyCode,
    description: intent.description,
    expiresAt: intent.expiresAt,
    methods: ['MOBILE_MONEY', 'WALLET'],
    sandbox: true,
  };
}

checkoutRouter.get('/links/:token', async (req, res) => {
  const link = await loadPaymentLink(String(req.params.token));
  const units = await minorUnitsOf(link.currencyCode);
  res.json({
    title: link.title,
    merchant: { name: link.business.tradingName, verified: link.business.kycStatus === 'APPROVED' },
    amount: link.amount === null ? null : fromMinorUnits(link.amount, units),
    currency: link.currencyCode,
    isActive: link.isActive && (!link.expiresAt || link.expiresAt > new Date()),
  });
});

checkoutRouter.post('/links/:token', async (req, res) => {
  const { amount } = z.object({ amount: z.string().trim().min(1).max(20).optional() }).parse(req.body ?? {});
  const minor = amount ? toMinorUnits(amount, await minorUnitsOf('TZS')) : undefined;
  const intent = await openPaymentLink(String(req.params.token), minor);
  res.status(201).json({ checkoutToken: intent.checkoutToken, ...(await summary(intent.checkoutToken)) });
});

checkoutRouter.get('/:token', async (req, res) => {
  res.json(await summary(String(req.params.token)));
});

checkoutRouter.post('/:token/mobile-money', async (req, res) => {
  const input = z.object({ phone }).parse(req.body);
  const intent = await payIntentWithMobileMoney(String(req.params.token), input.phone);
  res.status(202).json({ ...(await summary(intent.checkoutToken)), payer: maskPhone(input.phone) });
});

checkoutRouter.post('/:token/wallet', requireAuth, async (req, res) => {
  const input = z.object({ pin }).parse(req.body);
  const intent = await payIntentWithWallet(req.user!.id, String(req.params.token), input.pin);
  res.json(await summary(intent.checkoutToken));
});

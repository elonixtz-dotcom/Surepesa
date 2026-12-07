import { Request, Router } from 'express';
import { z } from 'zod';
import { AppError } from '../../lib/errors';
import { listBillers } from '../bills/bills.service';
import { presentInquiry } from '../bills/bills.routes';
import { posPaymentSchema } from './pos.policy';
import {
  authenticateTerminal, createTerminalPayment, listTerminalPayments, loadTerminalIntent,
  lockTerminal, lookupTerminalBill, pairTerminal, presentTerminalPayment, simulateTerminalPayment, unlockTerminal,
} from './pos.service';

export const posRouter = Router();
// Enrollment and session tokens must never be cached by an intermediary or browser service worker.
posRouter.use((_req, res, next) => { res.set('Cache-Control', 'no-store'); next(); });
const pin = z.string().regex(/^\d{6}$/, 'Enter the six-digit terminal PIN');
const id = (req: Request) => z.string().uuid().parse(req.params.id);

posRouter.post('/pair', async (req, res) => {
  const input = z.object({ code: z.string().min(8).max(30), pin }).strict().parse(req.body);
  res.status(201).json(await pairTerminal(input.code, input.pin));
});

posRouter.post('/unlock', async (req, res) => {
  const input = z.object({ pin }).strict().parse(req.body);
  res.json(await unlockTerminal(req.header('authorization'), input.pin));
});

posRouter.get('/me', async (req, res) => {
  const context = await authenticateTerminal(req.header('authorization'));
  res.json({ terminal: context.terminal, sandbox: true });
});

posRouter.post('/lock', async (req, res) => {
  await lockTerminal(await authenticateTerminal(req.header('authorization')));
  res.status(204).end();
});

posRouter.get('/billers', async (req, res) => {
  await authenticateTerminal(req.header('authorization'));
  const billers = await listBillers();
  res.json({ items: billers.filter(b => ['GOVERNMENT', 'ELECTRICITY', 'WATER', 'SCHOOL'].includes(b.category)).map(b => ({ code: b.code, name: b.name, category: b.category, referenceLabel: b.referenceLabel })), sandbox: true });
});

posRouter.post('/bill-inquiries', async (req, res) => {
  const context = await authenticateTerminal(req.header('authorization'));
  const input = z.object({ billerCode: z.string().trim().min(2).max(32).optional(), reference: z.string().trim().min(4).max(40) }).strict().parse(req.body);
  const inquiry = await lookupTerminalBill(context, input.reference, input.billerCode);
  const result = await presentInquiry(inquiry);
  // POS contract uses major-TZS decimal strings; the shared API's Money presentation includes currency.
  res.status(201).json({ ...result,
    amount: result.amount?.value ?? null, minAmount: result.minAmount?.value ?? null, maxAmount: result.maxAmount?.value ?? null,
    sandbox: true,
  });
});

posRouter.get('/payments', async (req, res) => {
  res.json(await listTerminalPayments(await authenticateTerminal(req.header('authorization'))));
});

posRouter.post('/payments', async (req, res) => {
  const context = await authenticateTerminal(req.header('authorization'));
  const input = posPaymentSchema.parse(req.body);
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 100 || !/^[A-Za-z0-9:_-]+$/.test(key)) throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 'Send a unique Idempotency-Key (8–100 letters, digits, colons, underscores or hyphens)', 400);
  res.status(201).json(await createTerminalPayment(context, input, key));
});

posRouter.get('/payments/:id', async (req, res) => {
  const context = await authenticateTerminal(req.header('authorization'));
  res.json(await presentTerminalPayment(await loadTerminalIntent(context, id(req))));
});

posRouter.post('/payments/:id/simulate', async (req, res) => {
  const context = await authenticateTerminal(req.header('authorization'));
  const input = z.object({ outcome: z.enum(['APPROVE', 'DECLINE']) }).strict().parse(req.body);
  res.json(await simulateTerminalPayment(context, id(req), input.outcome));
});

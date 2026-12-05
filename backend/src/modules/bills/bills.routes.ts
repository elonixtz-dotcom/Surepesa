import { Request, Router } from 'express';
import { Biller, BillInquiry } from '@prisma/client';
import { z } from 'zod';
import { AppError } from '../../lib/errors';
import { toMinorUnits } from '../../lib/money';
import { requireAuth } from '../../middleware/auth';
import { displayMoney, minorUnitsOf } from '../../services/receipt.service';
import { deleteSavedBill, inquireBill, inquireControlNumber, listBillers, listSavedBills, loadInquiry, payBill, saveBill } from './bills.service';

/**
 * Bills (MVP V2 Local payments): /v1/bills
 *   GET    /billers                 catalogue
 *   POST   /inquiries               automatic bill inquiry (control / meter number)
 *   POST   /payments                pay a verified inquiry (PIN + Idempotency-Key)
 *   GET    /saved | POST /saved | DELETE /saved/:id   saved / subscribed bills with reminders
 */
export const billsRouter = Router();
billsRouter.use(requireAuth);

const pin = z.string().regex(/^\d{4,6}$/, 'Enter your 4 to 6 digit PIN');

function idempotencyKey(req: Request): string {
  const key = req.header('idempotency-key');
  if (!key || key.length < 8 || key.length > 100) {
    throw new AppError('IDEMPOTENCY_KEY_REQUIRED', 'Send a unique Idempotency-Key header (8–100 characters)', 400);
  }
  return key;
}

const presentBiller = (b: Biller) => ({
  code: b.code,
  name: b.name,
  category: b.category,
  referenceLabel: b.referenceLabel,
});

export async function presentInquiry(i: BillInquiry & { biller: Biller }) {
  const money = (v: bigint | null) => (v == null ? null : displayMoney(v, i.currencyCode));
  return {
    id: i.id,
    status: i.status,
    biller: presentBiller(i.biller),
    reference: i.reference,
    beneficiaryName: i.beneficiaryName,
    description: i.description,
    amountType: i.amountType,
    amount: await money(i.amount),
    minAmount: await money(i.minAmount),
    maxAmount: await money(i.maxAmount),
    validUntil: i.validUntil,
    failureReason: i.failureReason,
    verifiedAt: i.createdAt,
  };
}

billsRouter.get('/billers', async (_req, res) => {
  res.json({ items: (await listBillers()).map(presentBiller) });
});

billsRouter.post('/inquiries', async (req, res) => {
  const input = z.object({ billerCode: z.string().trim().min(2).max(32).optional(), reference: z.string().trim().min(4).max(40) }).parse(req.body);
  const inquiry = input.billerCode
    ? await inquireBill(req.user!.id, input.billerCode, input.reference)
    : await inquireControlNumber(req.user!.id, input.reference);
  res.status(201).json(await presentInquiry(await loadInquiry(inquiry.id)));
});

billsRouter.post('/payments', async (req, res) => {
  const input = z
    .object({ inquiryId: z.string().uuid(), amount: z.string().trim().max(20).optional(), pin })
    .parse(req.body);
  const amount = input.amount ? toMinorUnits(input.amount, await minorUnitsOf('TZS')) : undefined;
  const { transaction, inquiry } = await payBill({
    payerId: req.user!.id,
    inquiryId: input.inquiryId,
    amount,
    pin: input.pin,
    idempotencyKey: idempotencyKey(req),
  });
  res.status(transaction.status === 'SUCCESS' ? 201 : 422).json({
    status: transaction.status,
    transactionId: transaction.id,
    reference: transaction.reference,
    amount: await displayMoney(transaction.amount, transaction.currencyCode),
    fee: await displayMoney(transaction.fee, transaction.currencyCode),
    bill: { reference: inquiry.reference, billerId: inquiry.billerId },
    failureReason: transaction.failureReason,
  });
});

billsRouter.get('/saved', async (req, res) => {
  const items = await listSavedBills(req.user!.id);
  res.json({
    items: items.map((s) => ({ id: s.id, biller: presentBiller(s.biller), reference: s.reference, nickname: s.nickname, reminderDay: s.reminderDay })),
  });
});

billsRouter.post('/saved', async (req, res) => {
  const input = z
    .object({
      billerCode: z.string().trim().min(2).max(32),
      reference: z.string().trim().min(4).max(40),
      nickname: z.string().trim().max(60).optional(),
      reminderDay: z.number().int().min(1).max(28).optional(),
    })
    .parse(req.body);
  const s = await saveBill(req.user!.id, input.billerCode, input.reference, input.nickname, input.reminderDay);
  res.status(201).json({ id: s.id, biller: presentBiller(s.biller), reference: s.reference, nickname: s.nickname, reminderDay: s.reminderDay });
});

billsRouter.delete('/saved/:id', async (req, res) => {
  await deleteSavedBill(req.user!.id, String(req.params.id));
  res.status(204).end();
});

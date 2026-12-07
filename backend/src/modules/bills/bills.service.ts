import { createHash } from 'node:crypto';
import { BillInquiry, Biller, Prisma, Transaction } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { AppError, PaymentRejectedError } from '../../lib/errors';
import { payMerchant } from '../../services/payment.service';
import { verifyPin } from '../../services/pin.service';
import { BillerAdapter, simulatedBiller } from '../../providers/simulated-biller';

/**
 * Bills with automatic inquiry (brief §3, §1 Local payments).
 *
 * The payer never types bill details: the biller is asked, and the verified institution,
 * beneficiary, description, amount and validity come back read-only. A stale inquiry is
 * re-run before payment; if the bill changed, the payer must review it again. Payment goes
 * to the biller's collection account through the shared merchant-payment engine.
 */

/** An inquiry older than this is re-checked with the biller before money moves. */
export const BILL_INQUIRY_FRESH_MS = 15 * 60_000;

let adapter: BillerAdapter = simulatedBiller;
/** Test hook: swap the biller adapter. */
export function setBillerAdapter(a: BillerAdapter): void {
  adapter = a;
}

export async function listBillers(): Promise<Biller[]> {
  return prisma.biller.findMany({ where: { isActive: true }, orderBy: { name: 'asc' } });
}

async function loadBiller(code: string): Promise<Biller> {
  const biller = await prisma.biller.findUnique({ where: { code: code.toUpperCase() } });
  if (!biller || !biller.isActive) throw new AppError('BILLER_NOT_FOUND', 'This biller is not available', 404);
  return biller;
}

/** Fingerprint of the verified fields: a re-inquiry that differs means the bill changed. */
export function billFingerprint(f: {
  reference: string;
  beneficiaryName?: string | null;
  amountType?: string | null;
  amount?: bigint | null;
  minAmount?: bigint | null;
  maxAmount?: bigint | null;
}): string {
  return createHash('sha256')
    .update([f.reference, f.beneficiaryName ?? '', f.amountType ?? '', f.amount ?? '', f.minAmount ?? '', f.maxAmount ?? ''].join('|'))
    .digest('hex');
}

/** Resolve a control number through the configured provider directory. Never select by regex alone. */
export async function inquireControlNumber(userId: string, rawReference: string): Promise<BillInquiry> {
  const reference = rawReference.replace(/\s+/g, '');
  if (!/^[0-9]{4,40}$/.test(reference)) throw new AppError('INVALID_BILL_REFERENCE', 'Enter a valid control number', 400);
  if (!adapter.resolveControlNumber) throw new AppError('BILL_DIRECTORY_UNAVAILABLE', 'Automatic institution lookup is unavailable', 503);
  const resolved = await adapter.resolveControlNumber(reference);
  if (!resolved) throw new AppError('CONTROL_NUMBER_NOT_RESOLVED', 'No institution could be verified for this control number', 404);
  return inquireBill(userId, resolved.billerCode, reference);
}

/** Asks the biller about a reference and records the verified result. */
export async function inquireBill(userId: string, billerCode: string, rawReference: string): Promise<BillInquiry> {
  const biller = await loadBiller(billerCode);
  const reference = rawReference.replace(/\s+/g, '');
  if (!new RegExp(biller.referencePattern).test(reference)) {
    throw new AppError('INVALID_BILL_REFERENCE', `Enter a valid ${biller.referenceLabel.toLowerCase()}`, 400);
  }
  const result = await adapter.inquire(biller.code, reference);
  const verified = result.status === 'VERIFIED';
  return prisma.billInquiry.create({
    data: {
      billerId: biller.id,
      userId,
      reference,
      status: result.status,
      beneficiaryName: result.beneficiaryName,
      description: result.description,
      amountType: result.amountType ?? 'FIXED',
      amount: result.amount,
      minAmount: result.minAmount,
      maxAmount: result.maxAmount,
      validUntil: result.validUntil,
      providerRef: result.providerRef,
      failureReason: result.failureReason,
      fingerprint: verified ? billFingerprint({ reference, ...result }) : null,
    },
  });
}

export async function loadInquiry(inquiryId: string): Promise<BillInquiry & { biller: Biller }> {
  const inquiry = await prisma.billInquiry.findUnique({ where: { id: inquiryId }, include: { biller: true } });
  if (!inquiry) throw new AppError('BILL_INQUIRY_NOT_FOUND', 'Look up the bill again', 404);
  return inquiry;
}

/** Validates the amount a payer wants to pay against the verified bill. */
export function resolveBillAmount(inquiry: Pick<BillInquiry, 'amountType' | 'amount' | 'minAmount' | 'maxAmount'>, requested?: bigint): bigint {
  if (inquiry.amountType === 'FIXED') {
    if (requested !== undefined && requested !== inquiry.amount) {
      throw new AppError('BILL_AMOUNT_FIXED', 'This bill has a fixed amount set by the biller', 400);
    }
    return inquiry.amount!;
  }
  if (requested === undefined) throw new AppError('AMOUNT_REQUIRED', 'Enter the amount to pay', 400);
  if ((inquiry.minAmount != null && requested < inquiry.minAmount) || (inquiry.maxAmount != null && requested > inquiry.maxAmount)) {
    throw new AppError('BILL_AMOUNT_OUT_OF_RANGE', 'The amount is outside what this biller accepts', 400);
  }
  return requested;
}

/**
 * Makes sure a verified inquiry is still payable right now. Fresh inquiries pass; stale ones
 * are re-run and must match the original fingerprint, otherwise the payer reviews again.
 */
export async function assertBillStillValid(inquiry: BillInquiry & { biller: Biller }): Promise<void> {
  if (inquiry.status !== 'VERIFIED') {
    throw new PaymentRejectedError('BILL_NOT_PAYABLE', inquiry.failureReason ?? 'This bill cannot be paid');
  }
  if (inquiry.validUntil && inquiry.validUntil <= new Date()) {
    throw new PaymentRejectedError('BILL_EXPIRED', 'This bill has expired. Look it up again.');
  }
  if (Date.now() - inquiry.createdAt.getTime() < BILL_INQUIRY_FRESH_MS) return;

  const again = await adapter.inquire(inquiry.biller.code, inquiry.reference);
  if (again.status !== 'VERIFIED') {
    throw new PaymentRejectedError('BILL_NOT_PAYABLE', again.failureReason ?? 'This bill is no longer payable');
  }
  if (billFingerprint({ reference: inquiry.reference, ...again }) !== inquiry.fingerprint) {
    throw new PaymentRejectedError('BILL_CHANGED', 'The bill changed since it was looked up. Review the new details and authorise again.');
  }
}

export interface PayBillInput {
  payerId: string;
  inquiryId: string;
  amount?: bigint;
  pin: string;
  idempotencyKey: string;
  pushBillSessionId?: string;
  /** Skip PIN check: the caller (PushBill) already verified the payer's authorisation. */
  preAuthorised?: boolean;
  /** Skip the stale-bill re-check: the caller just ran it. */
  alreadyValidated?: boolean;
}

/** Pays a verified bill from the payer's wallet to the biller's collection account. */
export async function payBill(input: PayBillInput): Promise<{ transaction: Transaction; inquiry: BillInquiry }> {
  const inquiry = await loadInquiry(input.inquiryId);
  // Only the person who looked it up (or a PushBill payer bound to it) may pay this inquiry.
  if (!input.pushBillSessionId && inquiry.userId !== input.payerId) {
    throw new AppError('BILL_INQUIRY_NOT_FOUND', 'Look up the bill again', 404);
  }
  const amount = resolveBillAmount(inquiry, input.amount);
  if (!input.preAuthorised) await verifyPin(input.payerId, input.pin);
  if (!input.alreadyValidated) await assertBillStillValid(inquiry);

  const txn = await payMerchant({
    payerUserId: input.payerId,
    businessId: inquiry.biller.businessId,
    amount,
    idempotencyKey: `bill:${inquiry.id}:${input.idempotencyKey}`,
    description: `${inquiry.biller.name} ${inquiry.reference}${inquiry.description ? ` — ${inquiry.description}` : ''}`,
    bill: { inquiryId: inquiry.id, billerId: inquiry.billerId, reference: inquiry.reference, amountType: inquiry.amountType },
  });
  if (txn.status === 'SUCCESS') {
    await prisma.billPayment
      .create({
        data: {
          inquiryId: inquiry.id,
          billerId: inquiry.billerId,
          payerId: input.payerId,
          reference: inquiry.reference,
          amount,
          transactionId: txn.id,
          pushBillSessionId: input.pushBillSessionId,
        },
      })
      .catch((err) => {
        // An idempotent replay returns the same transaction: the link already exists.
        if (!(err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002')) throw err;
      });
  }
  return { transaction: txn, inquiry };
}

// ─────────────────────── saved / subscribed bills ───────────────────────

export async function saveBill(userId: string, billerCode: string, reference: string, nickname?: string, reminderDay?: number) {
  const biller = await loadBiller(billerCode);
  const ref = reference.replace(/\s+/g, '');
  if (!new RegExp(biller.referencePattern).test(ref)) {
    throw new AppError('INVALID_BILL_REFERENCE', `Enter a valid ${biller.referenceLabel.toLowerCase()}`, 400);
  }
  return prisma.savedBill.upsert({
    where: { userId_billerId_reference: { userId, billerId: biller.id, reference: ref } },
    update: { nickname, reminderDay: reminderDay ?? null },
    create: { userId, billerId: biller.id, reference: ref, nickname, reminderDay },
    include: { biller: true },
  });
}

export async function listSavedBills(userId: string) {
  return prisma.savedBill.findMany({ where: { userId }, include: { biller: true }, orderBy: { createdAt: 'desc' } });
}

export async function deleteSavedBill(userId: string, id: string): Promise<void> {
  const { count } = await prisma.savedBill.deleteMany({ where: { id, userId } });
  if (count !== 1) throw new AppError('SAVED_BILL_NOT_FOUND', 'Saved bill not found', 404);
}

/**
 * Reminder sweep for saved bills: one in-app reminder on the chosen day of the month.
 * Reminders never pay automatically (automated debits need separate mandates, brief §1).
 */
export async function sendBillReminders(now = new Date()): Promise<number> {
  const day = now.getUTCDate();
  const due = await prisma.savedBill.findMany({ where: { reminderDay: day }, include: { biller: true } });
  const startOfDay = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), day));
  let sent = 0;
  for (const bill of due) {
    const already = await prisma.notification.findFirst({
      where: { userId: bill.userId, createdAt: { gte: startOfDay }, data: { path: ['savedBillId'], equals: bill.id } },
      select: { id: true },
    });
    if (already) continue;
    await prisma.notification.create({
      data: {
        userId: bill.userId,
        channel: 'IN_APP',
        title: `${bill.biller.name} bill reminder`,
        body: `Your ${bill.nickname ?? bill.biller.name} bill (${bill.reference}) is due. Open SurePesa to check and pay it.`,
        data: { savedBillId: bill.id },
      },
    });
    sent++;
  }
  return sent;
}

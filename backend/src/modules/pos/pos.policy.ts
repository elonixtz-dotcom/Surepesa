import { z } from 'zod';
import { AppError } from '../../lib/errors';

export const POS_SESSION_MS = 12 * 60 * 60_000;
export const POS_PAIRING_MS = 10 * 60_000;
export const POS_PIN_LOCK_MS = 30 * 60_000;
export const POS_PIN_ATTEMPTS = 5;
export const posPaymentSchema = z.object({
  amount: z.string().trim().regex(/^\d{1,8}(?:\.00)?$/, 'Enter a whole TZS amount'),
  rail: z.enum(['MOBILE_MONEY', 'QR', 'CARD', 'BANK', 'PUSH_BILL']),
  provider: z.string().trim().max(40).optional(),
  payerPhone: z.string().regex(/^070000000[1-9]$/, 'Use a test phone number, 0700000001–0700000009').optional(),
  billInquiryId: z.string().uuid().optional(),
}).strict();
export type PosPaymentInput = z.infer<typeof posPaymentSchema>;

export function assertPosPayment(input: PosPaymentInput): void {
  posPaymentSchema.parse(input);
  if (Number(input.amount) <= 0 || Number(input.amount) > 99_999_999) throw new AppError('INVALID_AMOUNT', 'Enter an amount from TZS 1 to 99,999,999', 400);
  const choices: Record<string, string[]> = {
    MOBILE_MONEY: ['M-Pesa', 'Mixx by Yas', 'Airtel Money', 'HaloPesa'],
    CARD: ['Visa', 'Mastercard', 'UnionPay'],
    BANK: ['CRDB Bank', 'Other bank'],
  };
  if (choices[input.rail] && !choices[input.rail]!.includes(input.provider ?? '')) throw new AppError('INVALID_PROVIDER', 'Select an available payment provider', 400);
  if (!choices[input.rail] && input.provider) throw new AppError('INVALID_PROVIDER', 'This payment method does not use a provider selection', 400);
  if ((input.rail === 'MOBILE_MONEY' || input.rail === 'PUSH_BILL') && !input.payerPhone) throw new AppError('TEST_PHONE_REQUIRED', 'Enter a test phone number', 400);
  if (input.billInquiryId && input.rail === 'PUSH_BILL') throw new AppError('BILL_METHOD_UNAVAILABLE', 'Choose mobile money, QR, card or bank for this bill', 400);
}

export function normalizePairingCode(code: string): string {
  return code.replace(/[\s-]/g, '').toUpperCase();
}

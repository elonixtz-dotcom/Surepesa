import { TransactionType, User } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { PaymentRejectedError } from '../../lib/errors';
import { formatMoney } from '../../lib/money';
import { limitBreach, startOfEatDay, TIER_LIMITS } from './kyc.rules';

/** Money a customer sends out of their own wallet: what the tier limits cap. */
const OUTGOING: TransactionType[] = [
  'P2P_TRANSFER',
  'MERCHANT_PAYMENT',
  'WITHDRAWAL',
  'AIRTIME_PURCHASE',
  'CARD_LOAD',
  'CIRCLE_CONTRIBUTION',
];

/**
 * Enforces the customer's tier limits before money leaves their wallet. An idempotent replay
 * of a transaction that already exists is never blocked (it moves no new money).
 */
export async function assertWithinKycLimits(user: Pick<User, 'id' | 'kycTier'>, amount: bigint, idempotencyKey?: string): Promise<void> {
  if (idempotencyKey) {
    const existing = await prisma.transaction.findUnique({
      where: { initiatorUserId_idempotencyKey: { initiatorUserId: user.id, idempotencyKey } },
      select: { id: true },
    });
    if (existing) return;
  }
  const spent = await prisma.transaction.aggregate({
    _sum: { amount: true },
    where: {
      initiatorUserId: user.id,
      type: { in: OUTGOING },
      status: { in: ['PENDING', 'PROCESSING', 'SUCCESS'] },
      createdAt: { gte: startOfEatDay(new Date()) },
    },
  });
  const breach = limitBreach(user.kycTier, amount, spent._sum.amount ?? 0n);
  if (!breach) return;
  const limits = TIER_LIMITS[user.kycTier];
  if (user.kycTier === 'TIER_0') {
    throw new PaymentRejectedError('KYC_REQUIRED', 'Verify your identity before sending money');
  }
  const upgrade = user.kycTier === 'TIER_1' ? ' Complete the selfie check to raise your limits.' : '';
  throw new PaymentRejectedError(
    breach === 'PER_TRANSACTION' ? 'KYC_TRANSACTION_LIMIT' : 'KYC_DAILY_LIMIT',
    breach === 'PER_TRANSACTION'
      ? `The most you can send at once is ${formatMoney(limits.perTransaction, 'TZS', 2)}.${upgrade}`
      : `This would exceed your daily limit of ${formatMoney(limits.daily, 'TZS', 2)}.${upgrade}`,
  );
}

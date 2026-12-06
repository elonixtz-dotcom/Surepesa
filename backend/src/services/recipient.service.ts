import { prisma } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { getProvider } from '../providers';
import { maskPhone, railName, registeredName } from './receipt.service';

export type RecipientLookup =
  | { type: 'P2P_TRANSFER'; recipientPhone: string }
  | { type: 'MOBILE_PAYOUT'; recipientPhone: string; network: string }
  | { type: 'MERCHANT_PAYMENT'; merchantCode: string };

/** Who a mobile money number belongs to, as the network registers it. */
export async function mobileAccountHolder(network: string, phoneNumber: string) {
  const lookup = await getProvider(network).lookupAccount(phoneNumber).catch(() => null);
  if (lookup && !lookup.valid) throw new AppError('ACCOUNT_INVALID', `${railName(network)} does not recognise this number`, 422);
  return { name: lookup?.accountName ?? null, account: maskPhone(phoneNumber) };
}

/**
 * The name behind a number or merchant code, shown as soon as it is typed (before the amount),
 * the way bank apps confirm the account holder, so a customer can stop before a wrong payment.
 */
export async function lookupRecipient(userId: string, input: RecipientLookup): Promise<{ name: string | null; account: string | null }> {
  switch (input.type) {
    case 'P2P_TRANSFER': {
      const user = await prisma.user.findUnique({ where: { phoneNumber: input.recipientPhone }, include: { profile: true } });
      if (!user || user.status !== 'ACTIVE') throw new AppError('RECIPIENT_NOT_FOUND', 'No active SurePesa account uses this number', 404);
      if (user.id === userId) throw new AppError('SELF_TRANSFER', 'You cannot send money to yourself');
      return { name: registeredName(user.profile), account: maskPhone(user.phoneNumber) };
    }
    case 'MOBILE_PAYOUT':
      return mobileAccountHolder(input.network, input.recipientPhone);
    case 'MERCHANT_PAYMENT': {
      const b = await prisma.business.findUnique({ where: { merchantCode: input.merchantCode.toUpperCase() } });
      if (!b || !b.isActive) throw new AppError('MERCHANT_NOT_FOUND', 'No merchant uses this code', 404);
      return { name: b.tradingName, account: b.merchantCode };
    }
  }
}

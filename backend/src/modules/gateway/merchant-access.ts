import { Business, MerchantRole } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { AppError } from '../../lib/errors';

/**
 * Merchant workspace roles (brief §5A). One identity, explicitly granted, server-enforced
 * roles; switching workspace changes context, never privileges. Every business route calls
 * requireBusinessRole — tenant isolation is checked on the server for each request.
 */

export const PERMISSIONS = {
  /** Team, outlets, devices and settings. */
  manageBusiness: ['OWNER'],
  /** Transactions, settlements, reports and reconciliation. */
  viewFinance: ['OWNER', 'FINANCE'],
  /** Payment requests, POS and QR acceptance. */
  acceptPayments: ['OWNER', 'FINANCE', 'CASHIER'],
  /** Sandbox API keys and webhooks. */
  manageIntegrations: ['OWNER', 'DEVELOPER'],
} as const satisfies Record<string, readonly MerchantRole[]>;

export interface BusinessAccess {
  business: Business;
  role: MerchantRole;
  /** Cashiers are limited to one outlet's payments. */
  outletId: string | null;
}

/** The caller's role in a business: the owner is OWNER; others need an active membership. */
export async function businessAccess(userId: string, businessId: string): Promise<BusinessAccess> {
  const business = await prisma.business.findUnique({ where: { id: businessId } });
  // Same error for "missing" and "not yours": never reveal another tenant's businesses.
  if (!business) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);
  if (business.ownerId === userId) return { business, role: 'OWNER', outletId: null };
  const member = await prisma.merchantMember.findUnique({ where: { businessId_userId: { businessId, userId } } });
  if (!member || !member.isActive) throw new AppError('BUSINESS_NOT_FOUND', 'Business not found', 404);
  return { business, role: member.role, outletId: member.outletId };
}

export async function requireBusinessRole(
  userId: string,
  businessId: string,
  allowed: readonly MerchantRole[],
): Promise<BusinessAccess> {
  const access = await businessAccess(userId, businessId);
  if (!allowed.includes(access.role)) {
    throw new AppError('BUSINESS_FORBIDDEN', 'Your role in this business does not allow this', 403);
  }
  return access;
}

/** Personal workspace plus every business the user may act for, with their role. */
export async function listWorkspaces(userId: string) {
  const [owned, memberships] = await Promise.all([
    prisma.business.findMany({ where: { ownerId: userId }, orderBy: { createdAt: 'asc' } }),
    prisma.merchantMember.findMany({ where: { userId, isActive: true }, include: { business: true } }),
  ]);
  return [
    { kind: 'PERSONAL' as const, id: userId, name: 'Personal', role: null },
    ...owned.map((b) => ({ kind: 'BUSINESS' as const, id: b.id, name: b.tradingName, role: 'OWNER' as MerchantRole })),
    ...memberships
      .filter((m) => m.business.ownerId !== userId)
      .map((m) => ({ kind: 'BUSINESS' as const, id: m.businessId, name: m.business.tradingName, role: m.role })),
  ];
}

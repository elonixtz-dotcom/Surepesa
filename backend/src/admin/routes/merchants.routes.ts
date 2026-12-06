import { Router } from 'express';
import { Prisma, KycStatus } from '@prisma/client';
import { z } from 'zod';
import { prisma, TX_OPTIONS } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { audit } from '../audit';
import { requirePermission } from '../auth';
import { can } from '../permissions';
import { displayName, money, pageParams, presentTransaction, transactionListInclude } from '../present';

export const merchantsRouter = Router();
merchantsRouter.use('/merchants', requirePermission('customers:view'));

const ownerSelect = { id: true, email: true, phoneNumber: true, profile: { select: { firstName: true, lastName: true } } } as const;
const merchantSelect = {
  id: true, tradingName: true, legalName: true, merchantCode: true, category: true, region: true,
  kycStatus: true, isActive: true, createdAt: true,
  owner: { select: ownerSelect },
  _count: { select: { outlets: true, posDevices: true, members: true } },
} satisfies Prisma.BusinessSelect;

merchantsRouter.get('/merchants', async (req, res) => {
  const filter = z.object({
    q: z.string().trim().max(120).optional(),
    kyc: z.nativeEnum(KycStatus).optional(),
    active: z.enum(['true', 'false']).optional(),
  }).parse(req.query);
  const { skip, take, page, pageSize } = pageParams(req.query);
  const q = filter.q;
  const where: Prisma.BusinessWhereInput = {
    ...(filter.kyc ? { kycStatus: filter.kyc } : {}),
    ...(filter.active !== undefined ? { isActive: filter.active === 'true' } : {}),
    ...(q ? { OR: [
      { tradingName: { contains: q, mode: 'insensitive' } },
      { legalName: { contains: q, mode: 'insensitive' } },
      { merchantCode: { contains: q, mode: 'insensitive' } },
    ] } : {}),
  };
  const [total, items, businesses, pending, activeDevices] = await Promise.all([
    prisma.business.count({ where }),
    prisma.business.findMany({ where, skip, take, orderBy: { createdAt: 'desc' }, select: merchantSelect }),
    prisma.business.count(),
    prisma.business.count({ where: { kycStatus: 'PENDING' } }),
    prisma.posDevice.count({ where: { status: 'ACTIVE', business: { isActive: true } } }),
  ]);
  res.json({ page, pageSize, total, summary: { businesses, pending, activeDevices }, items: items.map(b => ({
    ...b, owner: { id: b.owner.id, name: displayName(b.owner) },
  })) });
});

merchantsRouter.get('/merchants/:id', async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const b = await prisma.business.findUnique({ where: { id }, select: {
    ...merchantSelect, registrationNo: true, tin: true, phoneNumber: true, email: true, address: true,
    outlets: { orderBy: { createdAt: 'asc' }, select: { id: true, name: true, region: true, isActive: true }, take: 100 },
    posDevices: { orderBy: { createdAt: 'desc' }, select: { id: true, label: true, serial: true, kind: true, status: true, lastSeenAt: true, outlet: { select: { name: true } } }, take: 100 },
    members: { where: { isActive: true }, orderBy: { createdAt: 'asc' }, select: { id: true, role: true, user: { select: ownerSelect }, outlet: { select: { name: true } } }, take: 100 },
    wallets: { select: { id: true, currencyCode: true, balance: true, status: true } },
    kycSubmissions: { select: { id: true, status: true, submittedAt: true, reviewedAt: true, rejectionReason: true }, orderBy: { submittedAt: 'desc' }, take: 10 },
    paymentIntents: { select: { id: true, reference: true, channel: true, status: true, amount: true, currencyCode: true, createdAt: true, transaction: { select: { id: true, reference: true } }, outlet: { select: { name: true } }, posDevice: { select: { label: true } } }, orderBy: { createdAt: 'desc' }, take: 25 },
  } });
  if (!b) throw new AppError('MERCHANT_NOT_FOUND', 'Business not found', 404);
  const walletIds = b.wallets.map(w => w.id);
  const [txns, activeKeys, activeWebhooks] = await Promise.all([
    prisma.transaction.findMany({ where: { OR: [{ sourceWalletId: { in: walletIds } }, { destinationWalletId: { in: walletIds } }] }, include: transactionListInclude, orderBy: { createdAt: 'desc' }, take: 25 }),
    prisma.merchantApiKey.count({ where: { businessId: id, revokedAt: null } }),
    prisma.webhookEndpoint.count({ where: { businessId: id, isActive: true } }),
  ]);
  const compliance = can(req.admin!.role, 'kyc:review');
  await audit({ actorId: req.admin!.id, action: 'MERCHANT_VIEWED', entityType: 'Business', entityId: id, ipAddress: req.ip });
  const { registrationNo, tin, kycSubmissions, wallets, paymentIntents, members, owner, ...safe } = b;
  res.json({
    ...safe, registrationNo: compliance ? registrationNo : null, tin: compliance ? tin : null,
    owner: { id: owner.id, name: displayName(owner), email: owner.email, phoneNumber: owner.phoneNumber },
    members: members.map(m => ({ id: m.id, role: m.role, userId: m.user.id, name: displayName(m.user), outlet: m.outlet?.name ?? null })),
    wallets: await Promise.all(wallets.map(async w => ({ id: w.id, currency: w.currencyCode, status: w.status, balance: await money(w.balance, w.currencyCode) }))),
    verification: compliance ? kycSubmissions : [],
    paymentIntents: await Promise.all(paymentIntents.map(async p => ({ ...p, amount: await money(p.amount, p.currencyCode) }))),
    transactions: await Promise.all(txns.map(presentTransaction)),
    integrations: { activeKeys, activeWebhooks },
  });
});

// This controls new payment acceptance, not a wallet freeze or reversal of in-flight funds.
merchantsRouter.post('/merchants/:id/status', requirePermission('customers:status'), async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const input = z.object({ isActive: z.boolean(), reason: z.string().trim().min(5).max(500) }).parse(req.body);
  const result = await prisma.$transaction(async tx => {
    await tx.$queryRaw`SELECT id FROM businesses WHERE id = ${id}::uuid FOR UPDATE`;
    const b = await tx.business.findUnique({ where: { id }, select: { id: true, isActive: true, ownerId: true, tradingName: true } });
    if (!b) throw new AppError('MERCHANT_NOT_FOUND', 'Business not found', 404);
    if (b.isActive === input.isActive) throw new AppError('NO_CHANGE', 'Business payment acceptance is already in this state', 409);
    const updated = await tx.business.update({ where: { id }, data: { isActive: input.isActive }, select: { id: true, isActive: true } });
    await audit({ actorId: req.admin!.id, action: input.isActive ? 'MERCHANT_REACTIVATED' : 'MERCHANT_PAYMENT_ACCEPTANCE_PAUSED', entityType: 'Business', entityId: id, before: { isActive: b.isActive }, after: { isActive: input.isActive, reason: input.reason }, ipAddress: req.ip }, tx);
    await tx.notification.create({ data: { userId: b.ownerId, channel: 'IN_APP', title: input.isActive ? 'Business payment acceptance resumed' : 'Business payment acceptance paused', body: `${b.tradingName}: ${input.reason}`, data: { kind: 'MERCHANT_STATUS', businessId: id } } });
    return updated;
  }, TX_OPTIONS);
  res.json(result);
});

import { Router } from 'express';
import { DinerOrderStatus, Prisma } from '@prisma/client';
import { z } from 'zod';
import { prisma } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { audit } from '../audit';
import { requirePermission } from '../auth';
import { money, pageParams } from '../present';

/**
 * Back-office oversight for SurePesa Diner (restaurant table ordering).
 * Read-only: restaurants run their own menus, tables and orders. Operations staff
 * watch volume and spot orders that are stuck (never confirmed, or served but unpaid).
 */
export const dinerAdminRouter = Router();
dinerAdminRouter.use('/diner', requirePermission('customers:view'));

const DAY_MS = 24 * 60 * 60 * 1000;
/** A placed order nobody confirmed for this long needs a nudge to the restaurant. */
export const UNCONFIRMED_AFTER_MIN = 15;
/** A served order still unpaid after this long is a likely walk-out or a stuck payment. */
export const UNPAID_AFTER_MIN = 60;

const minutesAgo = (m: number) => new Date(Date.now() - m * 60 * 1000);

function stuckWhere(businessId?: string): Prisma.DinerOrderWhereInput {
  return {
    ...(businessId ? { businessId } : {}),
    OR: [
      { status: 'PLACED', createdAt: { lt: minutesAgo(UNCONFIRMED_AFTER_MIN) } },
      { status: 'SERVED', servedAt: { lt: minutesAgo(UNPAID_AFTER_MIN) } },
    ],
    createdAt: { gte: new Date(Date.now() - 7 * DAY_MS) },
  };
}

const orderSelect = {
  id: true, reference: true, status: true, total: true, currencyCode: true, createdAt: true,
  confirmedAt: true, servedAt: true, paidAt: true, cancelledAt: true, cancelReason: true,
  table: { select: { label: true } },
  business: { select: { id: true, tradingName: true, merchantCode: true } },
  paymentIntent: { select: { reference: true, status: true, transaction: { select: { id: true, reference: true } } } },
  _count: { select: { items: true } },
} satisfies Prisma.DinerOrderSelect;

type OrderRow = Prisma.DinerOrderGetPayload<{ select: typeof orderSelect }>;

async function presentOrder(o: OrderRow) {
  const stuck =
    (o.status === 'PLACED' && o.createdAt < minutesAgo(UNCONFIRMED_AFTER_MIN)) ? 'UNCONFIRMED'
    : (o.status === 'SERVED' && o.servedAt && o.servedAt < minutesAgo(UNPAID_AFTER_MIN)) ? 'UNPAID'
    : null;
  return {
    id: o.id, reference: o.reference, status: o.status, stuck,
    total: await money(o.total, o.currencyCode), currencyCode: o.currencyCode,
    table: o.table.label, items: o._count.items, business: o.business,
    createdAt: o.createdAt, confirmedAt: o.confirmedAt, servedAt: o.servedAt, paidAt: o.paidAt,
    cancelledAt: o.cancelledAt, cancelReason: o.cancelReason,
    payment: o.paymentIntent ? { reference: o.paymentIntent.reference, status: o.paymentIntent.status, transaction: o.paymentIntent.transaction } : null,
  };
}

/** Network-wide picture: who uses Diner, today's volume, and what needs attention. */
dinerAdminRouter.get('/diner/overview', async (_req, res) => {
  const since = new Date(Date.now() - DAY_MS);
  const [restaurants, byStatus, paid, stuck, tables] = await Promise.all([
    prisma.business.count({ where: { dinerTables: { some: {} } } }),
    prisma.dinerOrder.groupBy({ by: ['status'], where: { createdAt: { gte: since } }, _count: { _all: true } }),
    prisma.dinerOrder.aggregate({ where: { status: 'PAID', paidAt: { gte: since }, currencyCode: 'TZS' }, _sum: { total: true }, _count: { _all: true } }),
    prisma.dinerOrder.findMany({ where: stuckWhere(), select: orderSelect, orderBy: { createdAt: 'asc' }, take: 50 }),
    prisma.dinerTable.count({ where: { isActive: true } }),
  ]);
  const counts = Object.fromEntries(Object.values(DinerOrderStatus).map(s => [s, 0])) as Record<DinerOrderStatus, number>;
  for (const row of byStatus) counts[row.status] = row._count._all;
  res.json({
    restaurants, activeTables: tables,
    last24h: {
      orders: Object.values(counts).reduce((a, b) => a + b, 0),
      byStatus: counts,
      paidOrders: paid._count._all,
      paidTotal: await money(paid._sum.total ?? 0n, 'TZS'),
    },
    thresholds: { unconfirmedAfterMinutes: UNCONFIRMED_AFTER_MIN, unpaidAfterMinutes: UNPAID_AFTER_MIN },
    needsAttention: await Promise.all(stuck.map(presentOrder)),
  });
});

/** Restaurants using Diner, with their last-24h numbers. */
dinerAdminRouter.get('/diner/restaurants', async (req, res) => {
  const q = z.object({ q: z.string().trim().max(120).optional() }).parse(req.query).q;
  const { skip, take, page, pageSize } = pageParams(req.query);
  const where: Prisma.BusinessWhereInput = {
    dinerTables: { some: {} },
    ...(q ? { OR: [{ tradingName: { contains: q, mode: 'insensitive' } }, { merchantCode: { contains: q, mode: 'insensitive' } }] } : {}),
  };
  const [total, rows] = await Promise.all([
    prisma.business.count({ where }),
    prisma.business.findMany({ where, skip, take, orderBy: { tradingName: 'asc' }, select: {
      id: true, tradingName: true, merchantCode: true, region: true, isActive: true,
      _count: { select: { dinerTables: true, dinerMenuItems: true } },
    } }),
  ]);
  const ids = rows.map(r => r.id);
  const since = new Date(Date.now() - DAY_MS);
  const [orders, paid, stuck] = ids.length ? await Promise.all([
    prisma.dinerOrder.groupBy({ by: ['businessId'], where: { businessId: { in: ids }, createdAt: { gte: since } }, _count: { _all: true } }),
    prisma.dinerOrder.groupBy({ by: ['businessId'], where: { businessId: { in: ids }, status: 'PAID', paidAt: { gte: since }, currencyCode: 'TZS' }, _sum: { total: true } }),
    prisma.dinerOrder.groupBy({ by: ['businessId'], where: { ...stuckWhere(), businessId: { in: ids } }, _count: { _all: true } }),
  ]) : [[], [], []];
  const ordersBy = new Map(orders.map(o => [o.businessId, o._count._all]));
  const paidBy = new Map(paid.map(p => [p.businessId, p._sum.total ?? 0n]));
  const stuckBy = new Map(stuck.map(s => [s.businessId, s._count._all]));
  res.json({ page, pageSize, total, items: await Promise.all(rows.map(async r => ({
    id: r.id, tradingName: r.tradingName, merchantCode: r.merchantCode, region: r.region, isActive: r.isActive,
    tables: r._count.dinerTables, menuItems: r._count.dinerMenuItems,
    orders24h: ordersBy.get(r.id) ?? 0,
    paid24h: await money(paidBy.get(r.id) ?? 0n, 'TZS'),
    needsAttention: stuckBy.get(r.id) ?? 0,
  }))) });
});

/** One restaurant's Diner setup and recent orders, for the merchant detail page. */
dinerAdminRouter.get('/diner/restaurants/:id', async (req, res) => {
  const id = z.string().uuid().parse(req.params.id);
  const status = z.object({ status: z.nativeEnum(DinerOrderStatus).optional() }).parse(req.query).status;
  const b = await prisma.business.findUnique({ where: { id }, select: {
    id: true, tradingName: true, merchantCode: true,
    dinerTables: { orderBy: { label: 'asc' }, select: { id: true, label: true, isActive: true }, take: 200 },
    _count: { select: { dinerMenuItems: true } },
  } });
  if (!b) throw new AppError('MERCHANT_NOT_FOUND', 'Business not found', 404);
  const [soldOut, orders] = await Promise.all([
    prisma.dinerMenuItem.count({ where: { businessId: id, isAvailable: false } }),
    prisma.dinerOrder.findMany({ where: { businessId: id, ...(status ? { status } : {}) }, select: orderSelect, orderBy: { createdAt: 'desc' }, take: 50 }),
  ]);
  await audit({ actorId: req.admin!.id, action: 'DINER_RESTAURANT_VIEWED', entityType: 'Business', entityId: id, ipAddress: req.ip });
  res.json({
    id: b.id, tradingName: b.tradingName, merchantCode: b.merchantCode,
    tables: b.dinerTables, menu: { items: b._count.dinerMenuItems, soldOut },
    orders: await Promise.all(orders.map(presentOrder)),
  });
});

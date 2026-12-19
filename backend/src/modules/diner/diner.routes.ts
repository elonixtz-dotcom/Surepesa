import { Router } from 'express';
import { DinerMenuItem, DinerTable, PaymentIntent } from '@prisma/client';
import { z } from 'zod';
import { env } from '../../config/env';
import { fromMinorUnits, toMinorUnits } from '../../lib/money';
import { requireAuth } from '../../middleware/auth';
import { minorUnitsOf } from '../../services/receipt.service';
import { checkoutUrl } from '../gateway/gateway.service';
import { PERMISSIONS, requireBusinessRole } from '../gateway/merchant-access';
import {
  cancelOrder, confirmOrder, createMenuItem, createTable, DinerOrderWithItems, listMenu, listOrders, listTables,
  loadGuestOrder, loadTableByToken, MAX_ESTIMATE_MINUTES, MAX_LINES, MAX_QUANTITY, openBill, placeOrder,
  seedSampleMenu, serveOrder, setTableActive, updateMenuItem,
} from './diner.service';

/**
 * SurePesa Diner API.
 *
 * Public (guests, no account), mounted at /v1/diner:
 *   GET  /tables/:qr              restaurant, table and live menu
 *   POST /tables/:qr/orders       place an order (prices come from the server)
 *   GET  /orders/:guestToken      order status, countdown and bill
 *   POST /orders/:guestToken/bill open the bill once served -> hosted checkout URL
 *
 * Staff, mounted at /v1/business (signed in; roles checked per request):
 *   menu and tables need manageBusiness; orders need acceptPayments (cashier = waiter).
 */
export const dinerPublicRouter = Router();
export const dinerStaffRouter = Router();

const TOKEN = /^[0-9A-Z]{24}$/;
const token = (raw: unknown) => {
  const value = String(raw);
  return TOKEN.test(value) ? value : '';
};

const money = (minor: bigint, units: number) => fromMinorUnits(minor, units);
const tableUrl = (qrToken: string) => `${env.CHECKOUT_BASE_URL.replace(/\/checkout\/?$/, '').replace(/\/$/, '')}/diner/t/${qrToken}`;

function presentMenuItem(item: DinerMenuItem, units: number) {
  return {
    id: item.id, name: item.name, description: item.description, category: item.category,
    price: money(item.price, units), currency: item.currencyCode, imageUrl: item.imageUrl,
    isAvailable: item.isAvailable, sortOrder: item.sortOrder,
  };
}

function presentTable(table: DinerTable) {
  return { id: table.id, label: table.label, isActive: table.isActive, qrToken: table.qrToken, url: tableUrl(table.qrToken), createdAt: table.createdAt };
}

function presentOrder(order: DinerOrderWithItems & { paymentIntent?: PaymentIntent | null }, units: number, now = new Date()) {
  const readyBy = order.confirmedAt && order.estimateMinutes ? new Date(order.confirmedAt.getTime() + order.estimateMinutes * 60_000) : null;
  return {
    id: order.id,
    reference: order.reference,
    status: order.status,
    table: { id: order.table.id, label: order.table.label },
    items: order.items.map((line) => ({ menuItemId: line.menuItemId, name: line.name, quantity: line.quantity, unitPrice: money(line.unitPrice, units), lineTotal: money(line.lineTotal, units) })),
    note: order.note,
    total: money(order.total, units),
    currency: order.currencyCode,
    estimateMinutes: order.estimateMinutes,
    // Server clock for the countdown: survives refreshes and ignores a wrong phone clock.
    serverNow: now,
    readyBy,
    placedAt: order.createdAt,
    confirmedAt: order.confirmedAt,
    servedAt: order.servedAt,
    paidAt: order.paidAt,
    cancelledAt: order.cancelledAt,
    cancelReason: order.cancelReason,
    bill: order.paymentIntent ? { reference: order.paymentIntent.reference, status: order.status === 'PAID' ? 'SUCCEEDED' : order.paymentIntent.status } : null,
  };
}

// ─────────────────────── public ───────────────────────

dinerPublicRouter.get('/tables/:qr', async (req, res) => {
  const { table, business, menu } = await loadTableByToken(token(req.params.qr));
  const units = await minorUnitsOf('TZS');
  res.json({
    restaurant: { name: business.tradingName, verified: business.kycStatus === 'APPROVED' },
    table: { label: table.label },
    menu: menu.map((item) => presentMenuItem(item, units)),
    sandbox: true,
  });
});

const orderBody = z.object({
  items: z.array(z.object({ menuItemId: z.string().uuid(), quantity: z.number().int().min(1).max(MAX_QUANTITY) })).min(1).max(MAX_LINES),
  note: z.string().trim().max(280).optional(),
});

dinerPublicRouter.post('/tables/:qr/orders', async (req, res) => {
  const input = orderBody.parse(req.body);
  const order = await placeOrder(token(req.params.qr), input);
  res.status(201).json({ guestToken: order.guestToken, ...presentOrder(order, await minorUnitsOf(order.currencyCode)) });
});

dinerPublicRouter.get('/orders/:guestToken', async (req, res) => {
  const order = await loadGuestOrder(token(req.params.guestToken));
  res.json({
    restaurant: { name: order.business.tradingName },
    ...presentOrder(order, await minorUnitsOf(order.currencyCode)),
  });
});

dinerPublicRouter.post('/orders/:guestToken/bill', async (req, res) => {
  const { order, intent } = await openBill(token(req.params.guestToken));
  res.status(201).json({
    reference: order.reference,
    bill: { reference: intent.reference, status: intent.status, checkoutToken: intent.checkoutToken, checkoutUrl: checkoutUrl(intent.checkoutToken), expiresAt: intent.expiresAt },
  });
});

// ─────────────────────── staff ───────────────────────

dinerStaffRouter.use('/:businessId/diner', requireAuth);

const businessId = (raw: unknown) => z.string().uuid().parse(String(raw));
const amount = z.string().trim().regex(/^\d{1,9}(\.\d{1,2})?$/, 'Enter a price such as 7000');

dinerStaffRouter.get('/:businessId/diner/menu', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.acceptPayments);
  const units = await minorUnitsOf('TZS');
  res.json({ items: (await listMenu(id)).map((item) => presentMenuItem(item, units)) });
});

const menuBody = z.object({
  name: z.string().trim().min(2).max(80),
  description: z.string().trim().max(200).nullish(),
  category: z.string().trim().min(2).max(40),
  price: amount,
  imageUrl: z.string().url().max(500).refine((u) => u.startsWith('https://'), 'Use an https image link').nullish(),
  isAvailable: z.boolean().optional(),
  sortOrder: z.number().int().min(0).max(10_000).optional(),
});

dinerStaffRouter.post('/:businessId/diner/menu', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.manageBusiness);
  const input = menuBody.parse(req.body);
  const units = await minorUnitsOf('TZS');
  const item = await createMenuItem(id, { ...input, price: toMinorUnits(input.price, units) });
  res.status(201).json(presentMenuItem(item, units));
});

dinerStaffRouter.post('/:businessId/diner/menu/sample', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.manageBusiness);
  const units = await minorUnitsOf('TZS');
  res.status(201).json({ items: (await seedSampleMenu(id)).map((item) => presentMenuItem(item, units)) });
});

dinerStaffRouter.patch('/:businessId/diner/menu/:itemId', async (req, res) => {
  const id = businessId(req.params.businessId);
  // Marking an item sold out is a floor task; changing what is sold, or its price, is the owner's.
  const input = menuBody.partial().parse(req.body);
  const onlyAvailability = Object.keys(input).every((key) => key === 'isAvailable');
  await requireBusinessRole(req.user!.id, id, onlyAvailability ? PERMISSIONS.acceptPayments : PERMISSIONS.manageBusiness);
  const units = await minorUnitsOf('TZS');
  const { price, ...rest } = input;
  const item = await updateMenuItem(id, z.string().uuid().parse(req.params.itemId), { ...rest, ...(price ? { price: toMinorUnits(price, units) } : {}) });
  res.json(presentMenuItem(item, units));
});

dinerStaffRouter.get('/:businessId/diner/tables', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.acceptPayments);
  res.json({ items: (await listTables(id)).map(presentTable) });
});

dinerStaffRouter.post('/:businessId/diner/tables', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.manageBusiness);
  const { label } = z.object({ label: z.string().trim().min(1).max(40) }).parse(req.body);
  res.status(201).json(presentTable(await createTable(id, label)));
});

dinerStaffRouter.patch('/:businessId/diner/tables/:tableId', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.manageBusiness);
  const { isActive } = z.object({ isActive: z.boolean() }).parse(req.body);
  res.json(presentTable(await setTableActive(id, z.string().uuid().parse(req.params.tableId), isActive)));
});

const statusFilter = z.enum(['PLACED', 'CONFIRMED', 'SERVED', 'PAID', 'CANCELLED']);

dinerStaffRouter.get('/:businessId/diner/orders', async (req, res) => {
  const id = businessId(req.params.businessId);
  await requireBusinessRole(req.user!.id, id, PERMISSIONS.acceptPayments);
  const raw = typeof req.query.status === 'string' && req.query.status ? req.query.status.split(',') : [];
  const statuses = z.array(statusFilter).parse(raw);
  const units = await minorUnitsOf('TZS');
  const now = new Date();
  res.json({ serverNow: now, items: (await listOrders(id, statuses)).map((order) => presentOrder(order, units, now)) });
});

const orderAction = (path: string, run: (businessId: string, orderId: string, body: unknown) => Promise<DinerOrderWithItems>) =>
  dinerStaffRouter.post(`/:businessId/diner/orders/:orderId/${path}`, async (req, res) => {
    const id = businessId(req.params.businessId);
    await requireBusinessRole(req.user!.id, id, PERMISSIONS.acceptPayments);
    const order = await run(id, z.string().uuid().parse(req.params.orderId), req.body);
    res.json(presentOrder(order, await minorUnitsOf(order.currencyCode)));
  });

orderAction('confirm', (id, orderId, body) =>
  confirmOrder(id, orderId, z.object({ estimateMinutes: z.number().int().min(1).max(MAX_ESTIMATE_MINUTES) }).parse(body).estimateMinutes));
orderAction('serve', (id, orderId) => serveOrder(id, orderId));
orderAction('cancel', (id, orderId, body) =>
  cancelOrder(id, orderId, z.object({ reason: z.string().trim().min(2).max(200) }).parse(body).reason));

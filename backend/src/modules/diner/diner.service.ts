import { DinerOrder, DinerOrderStatus, Prisma } from '@prisma/client';
import { prisma } from '../../lib/prisma';
import { AppError } from '../../lib/errors';
import { newDinerOrderReference, newDinerToken } from '../../lib/reference';
import { createIntent, refreshIntent } from '../gateway/gateway.service';

/**
 * SurePesa Diner: order at the table, pay after service (product brief, 17 Dec 2026).
 *
 *   guest  scans table QR → menu → places order (no account)          PLACED
 *   staff  confirm with a service estimate (countdown is server time) CONFIRMED
 *   waiter marks the meal served after it reaches the table           SERVED
 *   guest  opens the bill → hosted checkout (PaymentIntent, DINER)    → PAID when it succeeds
 *
 * Diner owns the order; the gateway owns the money. Prices always come from the server's menu,
 * never from the guest's request, and the bill amount is the order total snapshot.
 */

export const MAX_LINES = 30;
export const MAX_QUANTITY = 20;
export const MAX_ESTIMATE_MINUTES = 180;
/** Unpaid bills reuse the gateway's checkout lifetime; a guest can reopen an expired one. */
const BILL_TTL_MINUTES = 30;

const orderInclude = { items: true, table: true } satisfies Prisma.DinerOrderInclude;
export type DinerOrderWithItems = Prisma.DinerOrderGetPayload<{ include: typeof orderInclude }>;

// ─────────────────────── menu ───────────────────────

export interface MenuItemInput {
  name: string;
  description?: string | null;
  category: string;
  price: bigint;
  imageUrl?: string | null;
  isAvailable?: boolean;
  sortOrder?: number;
}

function assertPrice(price: bigint) {
  if (price <= 0n) throw new AppError('INVALID_AMOUNT', 'Price must be greater than zero', 400);
}

export function listMenu(businessId: string, onlyAvailable = false) {
  return prisma.dinerMenuItem.findMany({
    where: { businessId, ...(onlyAvailable ? { isAvailable: true } : {}) },
    orderBy: [{ sortOrder: 'asc' }, { createdAt: 'asc' }], // the restaurant's order; sections follow their first item
  });
}

export async function createMenuItem(businessId: string, input: MenuItemInput) {
  assertPrice(input.price);
  return prisma.dinerMenuItem.create({ data: { businessId, ...input } });
}

export async function updateMenuItem(businessId: string, itemId: string, input: Partial<MenuItemInput>) {
  if (input.price !== undefined) assertPrice(input.price);
  const { count } = await prisma.dinerMenuItem.updateMany({ where: { id: itemId, businessId }, data: input });
  if (!count) throw new AppError('MENU_ITEM_NOT_FOUND', 'Menu item not found', 404);
  return prisma.dinerMenuItem.findUniqueOrThrow({ where: { id: itemId } });
}

/** A ready-made Tanzanian menu so a restaurant can test Diner without preparing its own. */
export const SAMPLE_MENU: { category: string; name: string; description: string; price: number }[] = [
  { category: 'Breakfast', name: 'Chai na maandazi', description: 'Spiced tea with two fresh maandazi', price: 3000 },
  { category: 'Breakfast', name: 'Supu ya ng’ombe', description: 'Beef soup with chapati', price: 6000 },
  { category: 'Mains', name: 'Wali na maharage', description: 'Coconut rice with bean stew', price: 7000 },
  { category: 'Mains', name: 'Pilau ya nyama', description: 'Spiced rice with beef and kachumbari', price: 12000 },
  { category: 'Mains', name: 'Ugali na samaki', description: 'Ugali with fried tilapia and greens', price: 15000 },
  { category: 'Mains', name: 'Nyama choma', description: 'Grilled goat, half kilo, with ndizi', price: 18000 },
  { category: 'Mains', name: 'Chipsi mayai', description: 'Chips omelette with salad', price: 6000 },
  { category: 'Mains', name: 'Mishkaki (4)', description: 'Beef skewers with chips', price: 10000 },
  { category: 'Sides', name: 'Chapati (2)', description: 'Soft layered chapati', price: 2000 },
  { category: 'Sides', name: 'Kachumbari', description: 'Tomato, onion and chilli salad', price: 2500 },
  { category: 'Drinks', name: 'Juisi ya parachichi', description: 'Fresh avocado juice', price: 4000 },
  { category: 'Drinks', name: 'Juisi ya miwa', description: 'Fresh sugarcane juice', price: 3000 },
  { category: 'Drinks', name: 'Maji (500 ml)', description: 'Bottled water', price: 1000 },
  { category: 'Drinks', name: 'Soda', description: 'Chilled soft drink', price: 1500 },
];

/** Adds the sample menu once; an existing menu is left untouched. */
export async function seedSampleMenu(businessId: string) {
  if (await prisma.dinerMenuItem.count({ where: { businessId } })) {
    throw new AppError('MENU_NOT_EMPTY', 'This restaurant already has a menu', 409);
  }
  await prisma.dinerMenuItem.createMany({
    data: SAMPLE_MENU.map((item, index) => ({
      businessId, category: item.category, name: item.name, description: item.description,
      price: BigInt(item.price) * 100n, sortOrder: index,
    })),
  });
  return listMenu(businessId);
}

// ─────────────────────── tables ───────────────────────

export function listTables(businessId: string) {
  return prisma.dinerTable.findMany({ where: { businessId }, orderBy: { createdAt: 'asc' } });
}

export async function createTable(businessId: string, label: string) {
  try {
    return await prisma.dinerTable.create({ data: { businessId, label, qrToken: newDinerToken() } });
  } catch (err) {
    if (err instanceof Prisma.PrismaClientKnownRequestError && err.code === 'P2002') {
      throw new AppError('TABLE_EXISTS', `A table called "${label}" already exists`, 409);
    }
    throw err;
  }
}

export async function setTableActive(businessId: string, tableId: string, isActive: boolean) {
  const { count } = await prisma.dinerTable.updateMany({ where: { id: tableId, businessId }, data: { isActive } });
  if (!count) throw new AppError('TABLE_NOT_FOUND', 'Table not found', 404);
  return prisma.dinerTable.findUniqueOrThrow({ where: { id: tableId } });
}

/** Public: the restaurant and live menu behind a table QR. */
export async function loadTableByToken(qrToken: string) {
  const table = await prisma.dinerTable.findUnique({ where: { qrToken }, include: { business: true } });
  if (!table || !table.isActive || !table.business.isActive) {
    throw new AppError('TABLE_NOT_FOUND', 'This table code is not active. Please ask a member of staff.', 404);
  }
  return { table, business: table.business, menu: await listMenu(table.businessId, true) };
}

// ─────────────────────── orders ───────────────────────

export interface PlaceOrderInput {
  items: { menuItemId: string; quantity: number }[];
  note?: string;
}

export async function placeOrder(qrToken: string, input: PlaceOrderInput): Promise<DinerOrderWithItems> {
  const { table } = await loadTableByToken(qrToken);
  if (!input.items.length) throw new AppError('ORDER_EMPTY', 'Choose at least one item', 400);
  if (input.items.length > MAX_LINES) throw new AppError('ORDER_TOO_LARGE', `An order can have at most ${MAX_LINES} lines`, 400);

  // Merge repeated lines, then price every line from the server's menu.
  const quantities = new Map<string, number>();
  for (const line of input.items) {
    if (!Number.isInteger(line.quantity) || line.quantity < 1) throw new AppError('INVALID_QUANTITY', 'Quantities must be whole numbers from 1', 400);
    quantities.set(line.menuItemId, (quantities.get(line.menuItemId) ?? 0) + line.quantity);
  }
  const menu = await prisma.dinerMenuItem.findMany({ where: { id: { in: [...quantities.keys()] }, businessId: table.businessId } });
  const byId = new Map(menu.map((item) => [item.id, item]));
  const lines = [...quantities].map(([menuItemId, quantity]) => {
    const item = byId.get(menuItemId);
    if (!item) throw new AppError('MENU_ITEM_NOT_FOUND', 'One of the items is not on this menu', 400);
    if (!item.isAvailable) throw new AppError('MENU_ITEM_UNAVAILABLE', `${item.name} is not available right now`, 409);
    if (quantity > MAX_QUANTITY) throw new AppError('INVALID_QUANTITY', `At most ${MAX_QUANTITY} of one item per order`, 400);
    return { menuItemId, name: item.name, unitPrice: item.price, quantity, lineTotal: item.price * BigInt(quantity) };
  });
  const total = lines.reduce((sum, line) => sum + line.lineTotal, 0n);

  return prisma.dinerOrder.create({
    data: {
      reference: newDinerOrderReference(),
      businessId: table.businessId,
      tableId: table.id,
      guestToken: newDinerToken(),
      note: input.note?.trim() || null,
      total,
      items: { create: lines },
    },
    include: orderInclude,
  });
}

/** Moves an order only from the expected states, so two staff taps cannot both win. */
async function moveOrder(
  where: Prisma.DinerOrderWhereInput,
  from: DinerOrderStatus[],
  data: Prisma.DinerOrderUpdateManyMutationInput,
  refusal: { code: string; message: string },
): Promise<DinerOrderWithItems> {
  const order = await prisma.dinerOrder.findFirst({ where });
  if (!order) throw new AppError('ORDER_NOT_FOUND', 'Order not found', 404);
  const { count } = await prisma.dinerOrder.updateMany({ where: { id: order.id, status: { in: from } }, data });
  if (!count) throw new AppError(refusal.code, refusal.message, 409);
  return prisma.dinerOrder.findUniqueOrThrow({ where: { id: order.id }, include: orderInclude });
}

export function confirmOrder(businessId: string, orderId: string, estimateMinutes: number) {
  if (!Number.isInteger(estimateMinutes) || estimateMinutes < 1 || estimateMinutes > MAX_ESTIMATE_MINUTES) {
    throw new AppError('INVALID_ESTIMATE', `The estimate must be 1 to ${MAX_ESTIMATE_MINUTES} minutes`, 400);
  }
  return moveOrder({ id: orderId, businessId }, ['PLACED'], { status: 'CONFIRMED', estimateMinutes, confirmedAt: new Date() },
    { code: 'ORDER_NOT_CONFIRMABLE', message: 'Only a new order can be confirmed' });
}

export function serveOrder(businessId: string, orderId: string) {
  return moveOrder({ id: orderId, businessId }, ['CONFIRMED'], { status: 'SERVED', servedAt: new Date() },
    { code: 'ORDER_NOT_SERVABLE', message: 'Confirm the order before marking it served' });
}

export async function cancelOrder(businessId: string, orderId: string, reason: string) {
  return moveOrder({ id: orderId, businessId }, ['PLACED', 'CONFIRMED'], { status: 'CANCELLED', cancelledAt: new Date(), cancelReason: reason },
    { code: 'ORDER_NOT_CANCELLABLE', message: 'A served or paid order cannot be cancelled' });
}

/**
 * Settles an order against its bill: a SERVED order whose payment intent succeeded becomes PAID.
 * Pull-based, so it is safe to call on every read; the conditional update makes it idempotent.
 */
export async function syncOrderPayment<T extends DinerOrder>(order: T): Promise<T> {
  if (order.status !== 'SERVED' || !order.paymentIntentId) return order;
  const intent = await prisma.paymentIntent.findUnique({ where: { id: order.paymentIntentId } });
  if (!intent) return order;
  const fresh = await refreshIntent(intent);
  if (fresh.status !== 'SUCCEEDED') return order;
  const paidAt = fresh.succeededAt ?? new Date();
  await prisma.dinerOrder.updateMany({ where: { id: order.id, status: 'SERVED' }, data: { status: 'PAID', paidAt } });
  return { ...order, status: 'PAID', paidAt };
}

export async function listOrders(businessId: string, statuses?: DinerOrderStatus[]) {
  const since = new Date(Date.now() - 24 * 60 * 60_000);
  const orders = await prisma.dinerOrder.findMany({
    where: { businessId, createdAt: { gte: since }, ...(statuses?.length ? { status: { in: statuses } } : {}) },
    include: { ...orderInclude, paymentIntent: true },
    orderBy: { createdAt: 'desc' },
    take: 200,
  });
  return Promise.all(orders.map((order) => syncOrderPayment(order)));
}

/** Public: the guest's view of their order. */
export async function loadGuestOrder(guestToken: string) {
  const order = await prisma.dinerOrder.findUnique({
    where: { guestToken },
    include: { ...orderInclude, business: true, paymentIntent: true },
  });
  if (!order) throw new AppError('ORDER_NOT_FOUND', 'This order does not exist', 404);
  return syncOrderPayment(order);
}

/**
 * Public: the guest opens the bill once the meal is served. The bill is a gateway payment intent
 * for exactly the order total. An open bill is reused; an expired, failed or cancelled one is
 * replaced (billAttempt makes each replacement's idempotency key unique, and concurrent opens of
 * the same attempt resolve to the same intent).
 */
export async function openBill(guestToken: string) {
  let order = await loadGuestOrder(guestToken);
  if (order.status === 'PAID') throw new AppError('BILL_ALREADY_PAID', 'This bill is already paid', 409);
  if (order.status !== 'SERVED') {
    throw new AppError('BILL_NOT_READY', 'The bill opens after the waiter marks your meal as served', 409);
  }
  if (order.paymentIntent) {
    const current = await refreshIntent(order.paymentIntent);
    if (current.status === 'CREATED' || current.status === 'PENDING' || current.status === 'SUCCEEDED') return { order, intent: current };
    const { count } = await prisma.dinerOrder.updateMany({
      where: { id: order.id, billAttempt: order.billAttempt },
      data: { billAttempt: { increment: 1 } },
    });
    if (count) order = await loadGuestOrder(guestToken);
  }
  const intent = await createIntent({
    businessId: order.businessId,
    amount: order.total,
    channel: 'DINER',
    description: `${order.table.label} · order ${order.reference}`,
    merchantReference: order.reference,
    idempotencyKey: `diner-${order.id}-${order.billAttempt}`,
    expiresInMinutes: BILL_TTL_MINUTES,
    metadata: { kind: 'DINER_BILL', orderId: order.id, table: order.table.label },
  });
  await prisma.dinerOrder.updateMany({ where: { id: order.id, status: 'SERVED' }, data: { paymentIntentId: intent.id } });
  return { order, intent };
}

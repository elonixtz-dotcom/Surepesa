import { randomUUID } from 'node:crypto';
import type { Server } from 'node:http';
import { afterAll, beforeAll, describe, expect, it, vi } from 'vitest';
import { prisma } from '../src/lib/prisma';
import { createApp } from '../src/app';
import { payIntentWithMobileMoney } from '../src/modules/gateway/gateway.service';
import { hashPassword } from '../src/lib/password';
import { randomBytes } from 'node:crypto';

// Only the signed-in identity is mocked; roles, tenancy, routes, gateway and ledger are real.
vi.mock('../src/middleware/auth', async () => {
  const { prisma: db } = await import('../src/lib/prisma.js');
  const { AppError } = await import('../src/lib/errors.js');
  return { requireAuth: async (req: any, _res: any, next: any) => {
    const user = typeof req.headers['x-test-user'] === 'string' ? await db.user.findUnique({ where: { id: req.headers['x-test-user'] } }) : null;
    if (!user) return next(new AppError('UNAUTHENTICATED', 'Test identity required', 401));
    req.user = user;
    next();
  } };
});

const hasDb = Boolean(process.env.DATABASE_URL);
let server: Server;
let base: string;

async function call(path: string, options: { method?: string; as?: string; body?: unknown } = {}) {
  const response = await fetch(base + path, {
    method: options.method ?? 'GET',
    headers: { ...(options.body === undefined ? {} : { 'content-type': 'application/json' }), ...(options.as ? { 'x-test-user': options.as } : {}) },
    ...(options.body === undefined ? {} : { body: JSON.stringify(options.body) }),
  });
  return { status: response.status, body: (await response.json().catch(() => null)) as any };
}

async function restaurant() {
  const owner = await prisma.user.create({ data: { email: `diner-${randomUUID()}@example.invalid`, status: 'ACTIVE' } });
  const business = await prisma.business.create({ data: { ownerId: owner.id, merchantCode: `SPD${randomUUID().slice(0, 8)}`, legalName: 'Diner test', tradingName: 'Mama Lishe Test Kitchen', kycStatus: 'APPROVED' } });
  const staff = `/v1/business/${business.id}/diner`;
  const menu = await call(`${staff}/menu/sample`, { method: 'POST', as: owner.id });
  expect(menu.status).toBe(201);
  const table = await call(`${staff}/tables`, { method: 'POST', as: owner.id, body: { label: 'Table 4' } });
  expect(table.status).toBe(201);
  return { owner, business, staff, menu: menu.body.items as any[], table: table.body };
}

describe.skipIf(!hasDb)('SurePesa Diner: table QR → order → served → paid (database)', () => {
  beforeAll(async () => {
    await new Promise<void>((resolve) => { server = createApp().listen(0, '127.0.0.1', () => resolve()); });
    const address = server.address();
    if (!address || typeof address === 'string') throw new Error('No test server port');
    base = `http://127.0.0.1:${address.port}`;
  });
  afterAll(() => new Promise<void>((resolve) => server.close(() => resolve())));

  it('runs the whole guest and staff journey and closes the bill through the gateway', async () => {
    const { staff, owner, menu, table } = await restaurant();
    expect(table.url).toContain(`/diner/t/${table.qrToken}`);

    const landing = await call(`/v1/diner/tables/${table.qrToken}`);
    expect(landing.status).toBe(200);
    expect(landing.body.restaurant.name).toBe('Mama Lishe Test Kitchen');
    expect(landing.body.table.label).toBe('Table 4');
    const pilau = landing.body.menu.find((m: any) => m.name === 'Pilau ya nyama');
    const juice = landing.body.menu.find((m: any) => m.name === 'Juisi ya miwa');

    // Repeated lines merge; a tampered price field is ignored because prices come from the menu.
    const placed = await call(`/v1/diner/tables/${table.qrToken}/orders`, { method: 'POST', body: {
      items: [{ menuItemId: pilau.id, quantity: 1 }, { menuItemId: juice.id, quantity: 2 }, { menuItemId: pilau.id, quantity: 1, price: '1' }],
      note: 'No chilli please',
    } });
    expect(placed.status).toBe(201);
    expect(placed.body.status).toBe('PLACED');
    expect(placed.body.total).toBe('30000.00'); // 2 × 12,000 + 2 × 3,000
    const guest = placed.body.guestToken as string;
    const orderId = placed.body.id as string;

    // The bill is not payable before service.
    expect((await call(`/v1/diner/orders/${guest}/bill`, { method: 'POST', body: {} })).body.error.code).toBe('BILL_NOT_READY');
    expect((await call(`${staff}/orders/${orderId}/serve`, { method: 'POST', as: owner.id, body: {} })).body.error.code).toBe('ORDER_NOT_SERVABLE');

    const confirmed = await call(`${staff}/orders/${orderId}/confirm`, { method: 'POST', as: owner.id, body: { estimateMinutes: 18 } });
    expect(confirmed.body.status).toBe('CONFIRMED');
    expect(new Date(confirmed.body.readyBy).getTime() - new Date(confirmed.body.confirmedAt).getTime()).toBe(18 * 60_000);
    // A second confirm (double tap, second device) is refused rather than restarting the timer.
    expect((await call(`${staff}/orders/${orderId}/confirm`, { method: 'POST', as: owner.id, body: { estimateMinutes: 5 } })).status).toBe(409);

    const kitchen = await call(`${staff}/orders?status=CONFIRMED`, { as: owner.id });
    expect(kitchen.body.items.map((o: any) => o.id)).toContain(orderId);

    expect((await call(`${staff}/orders/${orderId}/serve`, { method: 'POST', as: owner.id, body: {} })).body.status).toBe('SERVED');

    const bill = await call(`/v1/diner/orders/${guest}/bill`, { method: 'POST', body: {} });
    expect(bill.status).toBe(201);
    expect(bill.body.bill.checkoutUrl).toContain(bill.body.bill.checkoutToken);
    // Opening the bill twice gives the same checkout, not a second charge.
    const again = await call(`/v1/diner/orders/${guest}/bill`, { method: 'POST', body: {} });
    expect(again.body.bill.checkoutToken).toBe(bill.body.bill.checkoutToken);

    const checkout = await call(`/v1/checkout/${bill.body.bill.checkoutToken}`);
    expect(checkout.body.amount).toBe('30000.00');
    expect(checkout.body.merchant.name).toBe('Mama Lishe Test Kitchen');

    await payIntentWithMobileMoney(bill.body.bill.checkoutToken, '+255712345678');
    const paid = await call(`/v1/diner/orders/${guest}`);
    expect(paid.body.status).toBe('PAID');
    expect(paid.body.bill.status).toBe('SUCCEEDED');
    expect(paid.body.paidAt).toBeTruthy();
    expect((await call(`/v1/diner/orders/${guest}/bill`, { method: 'POST', body: {} })).body.error.code).toBe('BILL_ALREADY_PAID');
    expect(menu.length).toBeGreaterThan(10);
  }, 180_000); // ~40 sequential round trips to the remote test database

  it('refuses unavailable items, empty orders and inactive tables', async () => {
    const { staff, owner, menu, table } = await restaurant();
    const soda = menu.find((m) => m.name === 'Soda');
    const soldOut = await call(`${staff}/menu/${soda.id}`, { method: 'PATCH', as: owner.id, body: { isAvailable: false } });
    expect(soldOut.body.isAvailable).toBe(false);

    const landing = await call(`/v1/diner/tables/${table.qrToken}`);
    expect(landing.body.menu.some((m: any) => m.id === soda.id)).toBe(false);
    const order = await call(`/v1/diner/tables/${table.qrToken}/orders`, { method: 'POST', body: { items: [{ menuItemId: soda.id, quantity: 1 }] } });
    expect(order.body.error.code).toBe('MENU_ITEM_UNAVAILABLE');
    expect((await call(`/v1/diner/tables/${table.qrToken}/orders`, { method: 'POST', body: { items: [] } })).status).toBe(400);

    await call(`${staff}/tables/${table.id}`, { method: 'PATCH', as: owner.id, body: { isActive: false } });
    expect((await call(`/v1/diner/tables/${table.qrToken}`)).status).toBe(404);
  });

  it('keeps restaurants apart and limits cashiers to floor work', async () => {
    const a = await restaurant();
    const b = await restaurant();
    // An item from restaurant B cannot be ordered at restaurant A's table.
    const foreign = await call(`/v1/diner/tables/${a.table.qrToken}/orders`, { method: 'POST', body: { items: [{ menuItemId: b.menu[0].id, quantity: 1 }] } });
    expect(foreign.body.error.code).toBe('MENU_ITEM_NOT_FOUND');
    // B's owner cannot see or act on A's orders.
    expect((await call(`${a.staff}/orders`, { as: b.owner.id })).status).toBe(404);

    const cashier = await prisma.user.create({ data: { email: `diner-cashier-${randomUUID()}@example.invalid`, status: 'ACTIVE' } });
    await prisma.merchantMember.create({ data: { businessId: a.business.id, userId: cashier.id, role: 'CASHIER' } });
    expect((await call(`${a.staff}/menu/${a.menu[0].id}`, { method: 'PATCH', as: cashier.id, body: { isAvailable: false } })).status).toBe(200);
    expect((await call(`${a.staff}/menu/${a.menu[0].id}`, { method: 'PATCH', as: cashier.id, body: { price: '1' } })).status).toBe(403);
    expect((await call(`${a.staff}/tables`, { method: 'POST', as: cashier.id, body: { label: 'Table 9' } })).status).toBe(403);
  });

  it('serves the guest pages and only allows a Diner return link from checkout', async () => {
    const { table } = await restaurant();
    const pageRes = await fetch(`${base}/diner/t/${table.qrToken}`);
    expect(pageRes.status).toBe(200);
    expect(await pageRes.text()).toContain('/diner/assets/diner.js');
    expect((await fetch(`${base}/diner/t/not-a-token`)).status).toBe(404);
    const js = await (await fetch(`${base}/checkout/assets/checkout.js`)).text();
    expect(js).toContain('/^\\/diner\\/o\\/[0-9A-Z]{24}$/');
  });

  it('gives the admin console a read-only view of restaurants and stuck orders', { timeout: 180_000 }, async () => {
    const { business, menu, table } = await restaurant();
    const placed = await call(`/v1/diner/tables/${table.qrToken}/orders`, { method: 'POST', body: { items: [{ menuItemId: menu[0].id, quantity: 1 }] } });
    expect(placed.status).toBe(201);
    // Age the order past the "not confirmed" threshold.
    await prisma.dinerOrder.update({ where: { id: placed.body.id }, data: { createdAt: new Date(Date.now() - 20 * 60 * 1000) } });

    const password = randomBytes(18).toString('base64url');
    const email = `diner-admin-${randomUUID()}@example.test`;
    await prisma.adminUser.create({ data: { email, fullName: 'Test Support Agent', passwordHash: await hashPassword(password), role: 'SUPPORT' } });
    const login = await fetch(`${base}/admin/v1/auth/login`, { method: 'POST', headers: { 'content-type': 'application/json' }, body: JSON.stringify({ email, password }) });
    const { token } = (await login.json()) as { token: string };
    const admin = async (path: string) => {
      const r = await fetch(`${base}/admin/v1${path}`, { headers: { authorization: `Bearer ${token}` } });
      return { status: r.status, body: (await r.json()) as any };
    };

    const overview = await admin('/diner/overview');
    expect(overview.status).toBe(200);
    expect(overview.body.restaurants).toBeGreaterThanOrEqual(1);
    const stuck = overview.body.needsAttention.find((o: any) => o.id === placed.body.id);
    expect(stuck).toMatchObject({ stuck: 'UNCONFIRMED', status: 'PLACED', table: 'Table 4', business: { id: business.id } });
    expect(stuck).not.toHaveProperty('guestToken');

    const list = await admin(`/diner/restaurants?q=${business.merchantCode}`);
    expect(list.status).toBe(200);
    expect(list.body.items).toEqual([expect.objectContaining({ id: business.id, tables: 1, orders24h: 1, needsAttention: 1 })]);

    const detail = await admin(`/diner/restaurants/${business.id}`);
    expect(detail.status).toBe(200);
    expect(detail.body.menu.items).toBe(menu.length);
    expect(detail.body.tables).toEqual([expect.objectContaining({ label: 'Table 4', isActive: true })]);
    expect(detail.body.tables[0]).not.toHaveProperty('qrToken');
    expect(await prisma.auditLog.count({ where: { action: 'DINER_RESTAURANT_VIEWED', entityId: business.id } })).toBe(1);

    // Signed-out callers get nothing.
    expect((await fetch(`${base}/admin/v1/diner/overview`)).status).toBe(401);
  });
});

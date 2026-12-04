/** Sample data for `npm run demo`: an in-memory business workspace. Synthetic data only. */
import type { ApiKey, Outlet, PaymentIntent, PaymentLink, TeamMember, WebhookEndpoint } from '../lib/business';

const now = Date.now();
const iso = (minsAgo: number) => new Date(now - minsAgo * 60_000).toISOString();
const id = () => crypto.randomUUID();
const CHECKOUT = `${location.origin}/checkout`;

const state: { team: TeamMember[]; outlets: Outlet[]; intents: PaymentIntent[]; links: PaymentLink[]; keys: ApiKey[]; hooks: WebhookEndpoint[] } = {
  team: [
    { userId: 'u-owner', name: 'Juma Hamisi', phone: '+255 69* *** 008', role: 'OWNER', outlet: null },
    { userId: 'u-fin', name: 'Neema Mushi', phone: '+255 71* *** 431', role: 'FINANCE', outlet: null },
    { userId: 'u-cash', name: 'Baraka Said', phone: '+255 75* *** 902', role: 'CASHIER', outlet: { id: 'o-1', name: 'Kariakoo counter' } },
  ],
  outlets: [
    {
      id: 'o-1',
      name: 'Kariakoo counter',
      region: 'Dar es Salaam',
      address: 'Msimbazi St',
      devices: [
        { id: 'd-1', label: 'Till 1', kind: 'TERMINAL', status: 'ACTIVE', outletId: 'o-1' },
        { id: 'd-2', label: 'Baraka phone', kind: 'SMARTPHONE', status: 'ACTIVE', outletId: 'o-1' },
      ],
    },
  ],
  intents: [
    { id: id(), reference: 'PI-7Q2K9XW4', status: 'SUCCEEDED', channel: 'POS', amount: '18500.00', currency: 'TZS', description: 'Lunch x3', merchantReference: null, outletId: 'o-1', checkoutUrl: `${CHECKOUT}/DEMO0001`, expiresAt: iso(-10), succeededAt: iso(22), createdAt: iso(24) },
    { id: id(), reference: 'PI-M3N8B2LQ', status: 'PENDING', channel: 'DASHBOARD', amount: '42500.00', currency: 'TZS', description: 'Catering deposit', merchantReference: 'INV-1042', outletId: null, checkoutUrl: `${CHECKOUT}/DEMO0002`, expiresAt: iso(-50), succeededAt: null, createdAt: iso(8) },
    { id: id(), reference: 'PI-Z6C1V5RT', status: 'EXPIRED', channel: 'DASHBOARD', amount: '9000.00', currency: 'TZS', description: null, merchantReference: null, outletId: null, checkoutUrl: `${CHECKOUT}/DEMO0003`, expiresAt: iso(300), succeededAt: null, createdAt: iso(400) },
  ],
  links: [
    { id: id(), title: 'Weekly meal plan', amount: '35000.00', singleUse: false, isActive: true, expiresAt: null, url: `${CHECKOUT}/l/DEMOLINK01`, createdAt: iso(3000) },
    { id: id(), title: 'Tip jar', amount: null, singleUse: false, isActive: true, expiresAt: null, url: `${CHECKOUT}/l/DEMOLINK02`, createdAt: iso(9000) },
  ],
  keys: [{ id: id(), name: 'Website checkout', prefix: 'sp_test_4f9a', scopes: ['payment_intents:read', 'payment_intents:write'], environment: 'SANDBOX', lastUsedAt: iso(90), revokedAt: null, createdAt: iso(20000) }],
  hooks: [{ id: id(), url: 'https://example.com/hooks/surepesa', events: ['payment_intent.succeeded', 'payment_intent.failed'], isActive: true, createdAt: iso(20000) }],
};

const day = (d: number) => new Date(now - d * 86_400_000).toISOString().slice(0, 10);

/** Answers the business API paths the portal calls, from the in-memory state. */
export async function demoBusiness<T>(path: string, init: { method?: string; body?: unknown } = {}): Promise<T> {
  await new Promise((r) => setTimeout(r, 180));
  const method = init.method ?? 'GET';
  const body = (init.body ?? {}) as Record<string, unknown>;
  const rest = path.replace(/^\/v1\/business\/?/, '').split('?')[0]!.split('/').slice(1);
  const r = <X>(x: X) => x as unknown as T;

  if (path === '/v1/business/workspaces') return r({ items: [{ kind: 'BUSINESS', id: 'demo', name: 'Mama Ntilie Restaurant', role: 'OWNER' }] });
  switch (rest[0]) {
    case 'me':
      return r({
        business: { id: 'demo', tradingName: 'Mama Ntilie Restaurant', merchantCode: 'SPM100001' },
        role: 'OWNER',
        outletId: null,
        permissions: { manageBusiness: true, viewFinance: true, acceptPayments: true, manageIntegrations: true },
      });
    case 'team':
      if (method === 'POST') state.team.push({ userId: id(), name: null, phone: String(body.phoneNumber), role: body.role as TeamMember['role'], outlet: null });
      if (method === 'DELETE') state.team = state.team.filter((m) => m.userId !== rest[1]);
      return r({ items: state.team });
    case 'outlets':
      if (method === 'POST') {
        const o: Outlet = { id: id(), name: String(body.name), region: (body.region as string) ?? null, address: null, devices: [] };
        state.outlets.push(o);
        return r(o);
      }
      return r({ items: state.outlets });
    case 'devices': {
      if (rest[2] === 'status') {
        const d = state.outlets.flatMap((o) => o.devices).find((x) => x.id === rest[1])!;
        d.status = body.status as Outlet['devices'][number]['status'];
        return r(d);
      }
      const d: Outlet['devices'][number] = { id: id(), label: String(body.label), kind: body.kind as Outlet['devices'][number]['kind'], status: 'ACTIVE', outletId: String(body.outletId) };
      state.outlets.find((o) => o.id === body.outletId)?.devices.push(d);
      return r(d);
    }
    case 'pos':
    case 'payment-intents': {
      if (method === 'POST' && rest[2] === 'cancel') {
        const i = state.intents.find((x) => x.id === rest[1])!;
        i.status = 'CANCELLED';
        return r(i);
      }
      if (method === 'POST') {
        const ref = `PI-${Math.random().toString(36).slice(2, 10).toUpperCase()}`;
        const i: PaymentIntent = {
          id: id(), reference: ref, status: 'CREATED', channel: rest[0] === 'pos' ? 'POS' : 'DASHBOARD', amount: `${body.amount}.00`, currency: 'TZS',
          description: (body.description as string) ?? null, merchantReference: (body.merchantReference as string) ?? null, outletId: null,
          checkoutUrl: `${CHECKOUT}/${ref}`, expiresAt: iso(-15), succeededAt: null, createdAt: iso(0),
          ...(rest[0] === 'pos' ? { qrPayload: `000201010212${ref}5303834540${body.amount}5802TZ6304ABCD` } : {}),
        };
        state.intents.unshift(i);
        return r(i);
      }
      return rest[1] ? r(state.intents.find((x) => x.id === rest[1])) : r({ items: state.intents });
    }
    case 'payment-links':
      if (rest[2] === 'deactivate') {
        state.links.find((l) => l.id === rest[1])!.isActive = false;
        return r({ isActive: false });
      }
      if (method === 'POST') {
        const l: PaymentLink = { id: id(), title: String(body.title), amount: body.amount ? `${body.amount}.00` : null, singleUse: Boolean(body.singleUse), isActive: true, expiresAt: null, url: `${CHECKOUT}/l/${id().slice(0, 12)}`, createdAt: iso(0) };
        state.links.unshift(l);
        return r(l);
      }
      return r({ items: state.links });
    case 'api-keys':
      if (rest[2] === 'revoke') {
        state.keys.find((k) => k.id === rest[1])!.revokedAt = iso(0);
        return r({ revoked: true });
      }
      if (method === 'POST') {
        const k: ApiKey = { id: id(), name: String(body.name), prefix: `sp_test_${id().slice(0, 4)}`, scopes: body.scopes as string[], environment: 'SANDBOX', lastUsedAt: null, revokedAt: null, createdAt: iso(0) };
        state.keys.unshift(k);
        return r({ ...k, key: `${k.prefix}_${id().replace(/-/g, '')}` });
      }
      return r({ items: state.keys, availableScopes: ['payment_intents:read', 'payment_intents:write'] });
    case 'webhooks':
      if (rest[2] === 'disable') {
        state.hooks.find((h) => h.id === rest[1])!.isActive = false;
        return r({ isActive: false });
      }
      if (rest[2] === 'deliveries')
        return r({
          items: [
            { eventId: 'evt_demo_1', eventType: 'payment_intent.succeeded', status: 'DELIVERED', attempts: 1, lastStatusCode: 200, lastError: null, nextAttemptAt: null, deliveredAt: iso(22) },
            { eventId: 'evt_demo_2', eventType: 'payment_intent.failed', status: 'RETRYING', attempts: 2, lastStatusCode: 503, lastError: 'Service Unavailable', nextAttemptAt: iso(-5), deliveredAt: null },
          ],
        });
      if (method === 'POST') {
        const h: WebhookEndpoint = { id: id(), url: String(body.url), events: body.events as string[], isActive: true, createdAt: iso(0) };
        state.hooks.unshift(h);
        return r({ ...h, secret: `whsec_${id().replace(/-/g, '')}` });
      }
      return r({ items: state.hooks, availableEvents: ['payment_intent.succeeded', 'payment_intent.failed', 'payment_intent.expired', 'payment_intent.cancelled'] });
    case 'reports':
      return r({
        walletBalance: '1284500.00',
        settlementMode: 'SIMULATED',
        days: Array.from({ length: 7 }, (_, d) => {
          const gross = [182000, 96500, 240000, 0, 131000, 77500, 205000][d]!;
          const refunds = d === 2 ? 12000 : 0;
          return { day: day(d), gross: `${gross}.00`, refunds: `${refunds}.00`, net: `${gross - refunds}.00`, transactions: Math.round(gross / 9000) };
        }),
      });
  }
  throw new Error(`Demo: no fixture for ${method} ${path}`);
}

import { api, DEMO, download } from './api';
import { demoBusiness } from '../demo/business';

/**
 * Business workspace API (MVP V2): /v1/business/:businessId/...
 * The server resolves the caller's role on every call; the portal only hides what a role can't use.
 */

export type MerchantRole = 'OWNER' | 'FINANCE' | 'CASHIER' | 'DEVELOPER';

export interface Workspace {
  kind: 'PERSONAL' | 'BUSINESS';
  id: string;
  name: string;
  role: MerchantRole | null;
}

export interface BusinessAccess {
  business: { id: string; tradingName: string; merchantCode: string };
  role: MerchantRole;
  outletId: string | null;
  permissions: { manageBusiness: boolean; viewFinance: boolean; acceptPayments: boolean; manageIntegrations: boolean };
}

export interface TeamMember {
  userId: string;
  name: string | null;
  phone: string | null;
  role: MerchantRole;
  outlet: { id: string; name: string } | null;
}

export interface PosDevice {
  id: string;
  label: string;
  kind: 'TERMINAL' | 'SMARTPHONE' | 'PRINTED_QR';
  status: 'ACTIVE' | 'SUSPENDED' | 'RETIRED';
  outletId: string;
}

export interface Outlet {
  id: string;
  name: string;
  region: string | null;
  address: string | null;
  devices: PosDevice[];
}

export type IntentStatus = 'CREATED' | 'PENDING' | 'SUCCEEDED' | 'FAILED' | 'EXPIRED' | 'CANCELLED';

export interface PaymentIntent {
  id: string;
  reference: string;
  status: IntentStatus;
  channel: string;
  amount: string;
  currency: string;
  description: string | null;
  merchantReference: string | null;
  outletId: string | null;
  checkoutUrl: string;
  expiresAt: string;
  succeededAt: string | null;
  createdAt: string;
  qrPayload?: string;
}

export interface PaymentLink {
  id: string;
  title: string;
  amount: string | null;
  singleUse: boolean;
  isActive: boolean;
  expiresAt: string | null;
  url: string;
  createdAt: string;
}

export interface ApiKey {
  id: string;
  name: string;
  prefix: string;
  scopes: string[];
  environment: string;
  lastUsedAt: string | null;
  revokedAt: string | null;
  createdAt: string;
}

export interface WebhookEndpoint {
  id: string;
  url: string;
  events: string[];
  isActive: boolean;
  createdAt: string;
}

export interface WebhookDelivery {
  eventId: string;
  eventType: string;
  status: string;
  attempts: number;
  lastStatusCode: number | null;
  lastError: string | null;
  nextAttemptAt: string | null;
  deliveredAt: string | null;
}

export interface Settlements {
  walletBalance: string;
  settlementMode: 'SIMULATED' | string;
  days: { day: string; gross: string; refunds: string; net: string; transactions: number }[];
}

const b = (id: string) => `/v1/business/${encodeURIComponent(id)}`;

function call<T>(path: string, init?: { method?: string; body?: unknown }): Promise<T> {
  return DEMO ? demoBusiness<T>(path, init) : api<T>(path, init);
}

export const business = {
  workspaces: () => call<{ items: Workspace[] }>('/v1/business/workspaces').then((r) => r.items),
  access: (id: string) => call<BusinessAccess>(`${b(id)}/me`),

  team: (id: string) => call<{ items: TeamMember[] }>(`${b(id)}/team`).then((r) => r.items),
  addMember: (id: string, input: { phoneNumber: string; role: Exclude<MerchantRole, 'OWNER'>; outletId?: string }) =>
    call(`${b(id)}/team`, { method: 'POST', body: input }),
  removeMember: (id: string, userId: string) => call(`${b(id)}/team/${encodeURIComponent(userId)}`, { method: 'DELETE' }),

  outlets: (id: string) => call<{ items: Outlet[] }>(`${b(id)}/outlets`).then((r) => r.items),
  addOutlet: (id: string, input: { name: string; region?: string; address?: string }) => call<Outlet>(`${b(id)}/outlets`, { method: 'POST', body: input }),
  addDevice: (id: string, input: { outletId: string; kind: PosDevice['kind']; label: string }) => call<PosDevice>(`${b(id)}/devices`, { method: 'POST', body: input }),
  setDeviceStatus: (id: string, deviceId: string, status: PosDevice['status']) =>
    call<PosDevice>(`${b(id)}/devices/${encodeURIComponent(deviceId)}/status`, { method: 'POST', body: { status } }),
  posCharge: (id: string, input: { deviceId: string; amount: string; description?: string }) =>
    call<PaymentIntent>(`${b(id)}/pos/charges`, { method: 'POST', body: input }),

  intents: (id: string, status?: IntentStatus) =>
    call<{ items: PaymentIntent[] }>(`${b(id)}/payment-intents${status ? `?status=${status}` : ''}`).then((r) => r.items),
  intent: (id: string, intentId: string) => call<PaymentIntent>(`${b(id)}/payment-intents/${encodeURIComponent(intentId)}`),
  createIntent: (id: string, input: { amount: string; description?: string; merchantReference?: string; expiresInMinutes?: number }) =>
    call<PaymentIntent>(`${b(id)}/payment-intents`, { method: 'POST', body: input }),
  cancelIntent: (id: string, intentId: string) => call<PaymentIntent>(`${b(id)}/payment-intents/${encodeURIComponent(intentId)}/cancel`, { method: 'POST' }),

  links: (id: string) => call<{ items: PaymentLink[] }>(`${b(id)}/payment-links`).then((r) => r.items),
  createLink: (id: string, input: { title: string; amount?: string; singleUse?: boolean; expiresAt?: string }) =>
    call<PaymentLink>(`${b(id)}/payment-links`, { method: 'POST', body: input }),
  deactivateLink: (id: string, linkId: string) => call(`${b(id)}/payment-links/${encodeURIComponent(linkId)}/deactivate`, { method: 'POST' }),

  apiKeys: (id: string) => call<{ items: ApiKey[]; availableScopes: string[] }>(`${b(id)}/api-keys`),
  createApiKey: (id: string, input: { name: string; scopes: string[] }) => call<ApiKey & { key: string }>(`${b(id)}/api-keys`, { method: 'POST', body: input }),
  revokeApiKey: (id: string, keyId: string) => call(`${b(id)}/api-keys/${encodeURIComponent(keyId)}/revoke`, { method: 'POST' }),

  webhooks: (id: string) => call<{ items: WebhookEndpoint[]; availableEvents: string[] }>(`${b(id)}/webhooks`),
  createWebhook: (id: string, input: { url: string; events: string[] }) =>
    call<WebhookEndpoint & { secret: string }>(`${b(id)}/webhooks`, { method: 'POST', body: input }),
  disableWebhook: (id: string, endpointId: string) => call(`${b(id)}/webhooks/${encodeURIComponent(endpointId)}/disable`, { method: 'POST' }),
  deliveries: (id: string, endpointId: string) =>
    call<{ items: WebhookDelivery[] }>(`${b(id)}/webhooks/${encodeURIComponent(endpointId)}/deliveries`).then((r) => r.items),

  settlements: (id: string) => call<Settlements>(`${b(id)}/reports/settlements`),
  transactionsCsv: (id: string, from?: string, to?: string) => {
    const q = new URLSearchParams({ ...(from ? { from } : {}), ...(to ? { to } : {}) }).toString();
    return DEMO ? Promise.resolve(new Blob(['"created_at_utc","reference"\r\n'], { type: 'text/csv' })) : download(`${b(id)}/reports/transactions.csv${q ? `?${q}` : ''}`);
  },
};

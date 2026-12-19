import type { MerchantOverview, MerchantPaymentSources, PaymentRequest, PaymentSource } from './types';
import { demoOverview, demoPaymentRequest, demoPaymentSources } from '../demo/fixtures';
export type { CollectionTotals, MerchantPaymentSources, PaymentSource } from './types';

/**
 * Talks to Neon Auth (sign-in, session) and the SurePesa API.
 *
 * Neon Auth issues a session cookie on sign-in; `/auth/token` exchanges it for a short-lived
 * JWT that the API accepts. In development both sit behind the Vite proxy (/auth, /v1), so the
 * cookie is first-party. `npm run demo` serves sample data instead and needs neither.
 */
export const DEMO = import.meta.env.MODE === 'demo';

export class ApiError extends Error {
  constructor(
    message: string,
    readonly status: number,
    readonly code?: string,
  ) {
    super(message);
  }
}

let jwt: { token: string; expiresAt: number } | null = null;

/** The /auth proxy returns the API JWT with a successful sign-in, saving a /token call. */
function jwtFrom(res: Response): typeof jwt {
  const token = res.headers.get('set-auth-jwt');
  if (!token) return null;
  try {
    const exp = JSON.parse(atob(token.split('.')[1]!.replace(/-/g, '+').replace(/_/g, '/'))).exp as number;
    return { token, expiresAt: exp * 1000 };
  } catch {
    return null;
  }
}

async function authFetch(path: string, init: RequestInit = {}) {
  return fetch(`/auth/${path}`, { ...init, credentials: 'include', headers: { 'content-type': 'application/json', ...init.headers } });
}

export async function signIn(email: string, password: string): Promise<void> {
  if (DEMO) return;
  const res = await authFetch('sign-in/email', { method: 'POST', body: JSON.stringify({ email, password }) });
  if (!res.ok) throw await authError(res, 'The email or password is incorrect.');
  jwt = jwtFrom(res);
}

/** Friendly messages for Neon Auth (Better Auth) error codes. */
const AUTH_MESSAGES: Record<string, string> = {
  INVALID_EMAIL_OR_PASSWORD: 'The email or password is incorrect.',
  USER_ALREADY_EXISTS: 'An account with this email already exists. Sign in instead.',
  USER_ALREADY_EXISTS_USE_ANOTHER_EMAIL: 'An account with this email already exists. Sign in instead.',
  PASSWORD_TOO_SHORT: 'Use at least 8 characters for your password.',
  PASSWORD_TOO_LONG: 'That password is too long.',
  INVALID_EMAIL: 'Enter a valid email address.',
  EMAIL_NOT_VERIFIED: 'Verify your email address first. Check your inbox for the link.',
};

async function authError(res: Response, fallback: string): Promise<ApiError> {
  const body = await res.json().catch(() => null);
  const code = body?.code ?? body?.error?.code;
  return new ApiError(AUTH_MESSAGES[code] ?? body?.message ?? body?.error?.message ?? fallback, res.status, code);
}

/**
 * Creates a Neon Auth account. Resolves 'signed-in' when a session was started, or
 * 'verify-email' when the account must be confirmed by email first.
 */
export async function signUp(name: string, email: string, password: string): Promise<'signed-in' | 'verify-email'> {
  if (DEMO) return 'signed-in';
  const res = await authFetch('sign-up/email', { method: 'POST', body: JSON.stringify({ name, email, password }) });
  if (!res.ok) throw await authError(res, 'We could not create your account. Please try again.');
  jwt = jwtFrom(res);
  return (await accessToken()) ? 'signed-in' : 'verify-email';
}

export async function signOut(): Promise<void> {
  jwt = null;
  if (!DEMO) await authFetch('sign-out', { method: 'POST', body: '{}' }).catch(() => undefined);
}

/** A JWT for the API, refreshed a minute before it expires. Null when there is no session. */
async function accessToken(): Promise<string | null> {
  if (jwt && jwt.expiresAt - Date.now() > 60_000) return jwt.token;
  const res = await authFetch('token');
  if (!res.ok) return null;
  const token = (await res.json().catch(() => null))?.token as string | undefined;
  if (!token) return null;
  const exp = JSON.parse(atob(token.split('.')[1]!.replace(/-/g, '+').replace(/_/g, '/'))).exp as number;
  jwt = { token, expiresAt: exp * 1000 };
  return token;
}

async function api<T>(path: string, init: { method?: string; body?: unknown } = {}): Promise<T> {
  const token = await accessToken();
  if (!token) throw new ApiError('Please sign in', 401, 'SIGNED_OUT');
  const res = await fetch(path, {
    method: init.method ?? 'GET',
    headers: { authorization: `Bearer ${token}`, ...(init.body ? { 'content-type': 'application/json' } : {}) },
    body: init.body ? JSON.stringify(init.body) : undefined,
  });
  const body = await res.json().catch(() => null);
  if (!res.ok) throw new ApiError(body?.error?.message ?? 'Something went wrong', res.status, body?.error?.code);
  return body as T;
}

export async function loadOverview(businessId?: string): Promise<MerchantOverview> {
  if (DEMO) return demoOverview(businessId);
  return api<MerchantOverview>(`/v1/merchant/overview${businessId ? `?businessId=${businessId}` : ''}`);
}

/** A single-use TANQR payment request for a fixed amount (expires after 15 minutes). */
export interface StaticMerchantQr { type: 'STATIC'; merchantCode: string; payload: string; }
export async function loadStaticMerchantQr(merchantCode: string): Promise<StaticMerchantQr> {
  if (DEMO) throw new ApiError('A verified static TANQR payload is not available in demo mode.', 400, 'DEMO_ONLY');
  return api<StaticMerchantQr>(`/v1/merchants/${encodeURIComponent(merchantCode)}/qr`);
}

export async function createPaymentRequest(merchantCode: string, amount: string): Promise<PaymentRequest> {
  if (DEMO) return demoPaymentRequest(merchantCode, amount);
  return api<PaymentRequest>(`/v1/merchants/${encodeURIComponent(merchantCode)}/qr?amount=${encodeURIComponent(amount)}`);
}

/** True if a Neon Auth session already exists (returning visitor). */
export async function hasSession(): Promise<boolean> {
  if (DEMO) return true;
  return (await accessToken()) !== null;
}

export interface MerchantSession {
  email: string | null;
  name: string | null;
  phone: string | null;
  profileComplete: boolean;
  businesses: { id: string; tradingName: string; merchantCode: string; role?: string }[];
}

/** Also provisions the SurePesa user on the first call after sign-up. */
export async function loadSession(): Promise<MerchantSession> {
  if (DEMO) return { email: 'demo@surepesa.test', name: 'JUMA HAMISI', phone: '+255 69* *** 008', profileComplete: true, businesses: [{ id: 'demo', tradingName: 'Mama Ntilie Restaurant', merchantCode: 'SPM100001', role: 'OWNER' }] };
  await api('/v1/me');
  const [session, workspaces] = await Promise.all([
    api<MerchantSession>('/v1/merchant/session'),
    api<{ items: { kind: string; id: string; name: string; role: string | null }[] }>('/v1/business/workspaces'),
  ]);
  const businessWorkspaces = workspaces.items.filter(w => w.kind === 'BUSINESS');
  const businesses = businessWorkspaces.map(w => {
    const owned = session.businesses.find(b => b.id === w.id);
    return owned ? { ...owned, role: w.role ?? 'OWNER' } : { id: w.id, tradingName: w.name, merchantCode: '', role: w.role ?? 'MEMBER' };
  });
  return { ...session, businesses };
}

export async function saveProfile(input: { firstName: string; lastName: string; phoneNumber: string }): Promise<void> {
  if (DEMO) return;
  await api('/v1/me/onboarding', { method: 'POST', body: input });
}

export interface BusinessInput {
  legalName: string;
  tradingName: string;
  category: string;
  region: string;
  phoneNumber?: string;
  registrationNo?: string;
  tin?: string;
}

/** Update only the business contact number; never resubmit verified legal identifiers. */
export async function saveBusinessPhone(businessId: string, phoneNumber: string): Promise<void> {
  if (DEMO) throw new ApiError('Saving business details requires a real test account.', 400, 'DEMO_ONLY');
  await api('/v1/merchant/businesses/' + encodeURIComponent(businessId), { method: 'PATCH', body: { phoneNumber } });
}

export async function registerBusiness(input: BusinessInput): Promise<{ id: string; merchantCode: string }> {
  if (DEMO) return { id: 'demo', merchantCode: 'SPM100001' };
  return api('/v1/merchant/businesses', { method: 'POST', body: input });
}



// ───────────────── Merchant workspace APIs ─────────────────

export interface MerchantBusinessAccess {
  business: { id: string; tradingName: string; merchantCode: string; isActive?: boolean; kycStatus?: string };
  role: 'OWNER' | 'FINANCE' | 'CASHIER' | 'DEVELOPER';
  outletId: string | null;
  permissions: { manageBusiness: boolean; viewFinance: boolean; acceptPayments: boolean; manageIntegrations: boolean };
}
export async function loadMerchantBusinessAccess(businessId: string): Promise<MerchantBusinessAccess> {
  if (DEMO) return { business: { id: 'demo', tradingName: 'Mama Ntilie Restaurant', merchantCode: 'SPM100001' }, role: 'OWNER', outletId: null, permissions: { manageBusiness: true, viewFinance: true, acceptPayments: true, manageIntegrations: true } };
  return api<MerchantBusinessAccess>(businessPath(businessId, 'me'));
}

export interface MerchantOutlet {
  id: string;
  businessId: string;
  name: string;
  region: string | null;
  address: string | null;
  isActive: boolean;
  createdAt: string;
  devices: MerchantPosDevice[];
}
export interface MerchantPosDevice {
  id: string;
  businessId: string;
  outletId: string;
  kind: 'TERMINAL' | 'SMARTPHONE' | 'PRINTED_QR';
  label: string;
  serial: string;
  status: 'ACTIVE' | 'SUSPENDED' | 'RETIRED';
  lastSeenAt: string | null;
  pairedAt?: string | null;
  cashierName?: string | null;
  createdAt: string;
}
export interface MerchantPosPairing {
  code: string;
  expiresAt: string;
  deviceId: string;
  deviceLabel: string;
  outletName: string;
  cashierName: string;
  sandbox: true;
}
export interface MerchantTeamMember {
  userId: string;
  name: string | null;
  phone: string | null;
  role: 'OWNER' | 'FINANCE' | 'CASHIER' | 'DEVELOPER';
  outlet: { id: string; name: string } | null;
}
export interface MerchantIntent {
  id: string;
  reference: string;
  status: 'CREATED' | 'PENDING' | 'SUCCEEDED' | 'FAILED' | 'EXPIRED' | 'CANCELLED';
  channel: string;
  amount: string;
  amountMinor: string;
  currency: string;
  description: string | null;
  merchantReference: string | null;
  outletId: string | null;
  checkoutUrl: string | null;
  transactionId: string | null;
  expiresAt: string;
  succeededAt: string | null;
  createdAt: string;
  purpose?: 'MERCHANT' | 'BILL';
  destination?: string | null;
  billReference?: string | null;
  rail?: string | null;
  provider?: string | null;
  paymentSource?: PaymentSource;
}
export interface MerchantPaymentLink {
  id: string;
  title: string;
  amount: string | null;
  singleUse: boolean;
  isActive: boolean;
  expiresAt: string | null;
  url: string;
  createdAt: string;
}
export interface MerchantApiKey {
  id: string;
  name: string;
  prefix: string;
  scopes: string[];
  environment: string;
  lastUsedAt: string | null;
  revokedAt: string | null;
  createdAt: string;
}
export interface MerchantWebhook {
  id: string;
  url: string;
  events: string[];
  isActive: boolean;
  createdAt: string;
}

const businessPath = (businessId: string, suffix: string) =>
  `/v1/business/${encodeURIComponent(businessId)}/${suffix}`;

export async function loadOutlets(businessId: string): Promise<MerchantOutlet[]> {
  if (DEMO) return [];
  return (await api<{ items: MerchantOutlet[] }>(businessPath(businessId, 'outlets'))).items;
}
export async function createOutlet(businessId: string, input: { name: string; region?: string; address?: string }): Promise<MerchantOutlet> {
  if (DEMO) return { id: `demo-${Date.now()}`, businessId, name: input.name, region: input.region ?? null, address: input.address ?? null, isActive: true, createdAt: new Date().toISOString(), devices: [] };
  return api<MerchantOutlet>(businessPath(businessId, 'outlets'), { method: 'POST', body: input });
}
export async function createPosDevice(businessId: string, input: { outletId: string; kind: MerchantPosDevice['kind']; label: string }): Promise<MerchantPosDevice> {
  if (DEMO) return { id: `demo-${Date.now()}`, businessId, outletId: input.outletId, kind: input.kind, label: input.label, serial: `SP-POS-DEMO${Date.now().toString().slice(-5)}`, status: 'ACTIVE', lastSeenAt: null, createdAt: new Date().toISOString() };
  return api<MerchantPosDevice>(businessPath(businessId, 'devices'), { method: 'POST', body: input });
}
export async function setPosDeviceStatus(businessId: string, deviceId: string, status: MerchantPosDevice['status']): Promise<MerchantPosDevice> {
  if (DEMO) throw new ApiError('Device status changes are not persisted in demo mode.', 400, 'DEMO_ONLY');
  return api<MerchantPosDevice>(businessPath(businessId, `devices/${encodeURIComponent(deviceId)}/status`), { method: 'POST', body: { status } });
}
export async function createPosPairing(businessId: string, deviceId: string, cashierUserId?: string): Promise<MerchantPosPairing> {
  if (DEMO) throw new ApiError('Terminal pairing requires the connected sandbox API.', 400, 'DEMO_ONLY');
  return api<MerchantPosPairing>(businessPath(businessId, `devices/${encodeURIComponent(deviceId)}/pairing`), {
    method: 'POST', body: cashierUserId ? { cashierUserId } : {},
  });
}
export async function revokePosPairing(businessId: string, deviceId: string): Promise<void> {
  if (DEMO) throw new ApiError('Terminal pairing requires the connected sandbox API.', 400, 'DEMO_ONLY');
  await api(businessPath(businessId, `devices/${encodeURIComponent(deviceId)}/pairing`), { method: 'DELETE' });
}
export async function loadTeam(businessId: string): Promise<MerchantTeamMember[]> {
  if (DEMO) return [{ userId: 'demo-owner', name: 'Juma Hamisi', phone: '+255 69* *** 008', role: 'OWNER', outlet: null }];
  return (await api<{ items: MerchantTeamMember[] }>(businessPath(businessId, 'team'))).items;
}
export async function inviteTeamMember(businessId: string, input: { phoneNumber: string; role: 'FINANCE' | 'CASHIER' | 'DEVELOPER'; outletId?: string }): Promise<{ userId: string; role: string; outletId: string | null }> {
  if (DEMO) return { userId: `demo-${Date.now()}`, role: input.role, outletId: input.outletId ?? null };
  return api(businessPath(businessId, 'team'), { method: 'POST', body: input });
}
export async function removeTeamMember(businessId: string, userId: string): Promise<void> {
  if (DEMO) return;
  await api(businessPath(businessId, `team/${encodeURIComponent(userId)}`), { method: 'DELETE' });
}
export interface MerchantPosCharge extends MerchantIntent {
  qrPayload: string;
}

export async function createPosCharge(businessId: string, input: { deviceId: string; amount: string; description?: string }): Promise<MerchantPosCharge> {
  if (DEMO) throw new ApiError('A scannable POS charge requires the connected sandbox API. Demo mode cannot create a real TANQR.', 400, 'DEMO_ONLY');
  return api<MerchantPosCharge>(businessPath(businessId, 'pos/charges'), { method: 'POST', body: input });
}

export async function loadPaymentIntent(businessId: string, intentId: string): Promise<MerchantPaymentReceipt> {
  if (DEMO) throw new ApiError('Payment status checks require the connected sandbox API.', 400, 'DEMO_ONLY');
  return api<MerchantPaymentReceipt>(businessPath(businessId, `payment-intents/${encodeURIComponent(intentId)}`));
}

export interface MerchantPaymentReceipt extends MerchantIntent {
  attempts: { method: string; status: string; payerPhone: string | null; failureReason: string | null; createdAt: string }[];
}

export interface MerchantActivity {
  summary: { total: number; created: number; pending: number; succeeded: number; failed: number; expired: number; cancelled: number };
  items: (MerchantIntent & {
    outletName: string | null;
    deviceLabel: string | null;
    deviceSerial: string | null;
    transaction: { id: string; reference: string; status: string; provider: string | null; createdAt: string; completedAt: string | null } | null;
  })[];
}

export async function loadMerchantActivity(businessId: string, input: { day?: string; status?: MerchantIntent['status']; channel?: 'API' | 'DASHBOARD' | 'PAYMENT_LINK' | 'POS'; limit?: number } = {}): Promise<MerchantActivity> {
  if (DEMO) return { summary: { total: 0, created: 0, pending: 0, succeeded: 0, failed: 0, expired: 0, cancelled: 0 }, items: [] };
  const params = new URLSearchParams();
  if (input.day) params.set('day', input.day);
  if (input.status) params.set('status', input.status);
  if (input.channel) params.set('channel', input.channel);
  if (input.limit) params.set('limit', String(input.limit));
  const query = params.toString();
  return api<MerchantActivity>(businessPath(businessId, `activity${query ? `?${query}` : ''}`));
}

export async function loadPaymentIntents(businessId: string, status?: MerchantIntent['status']): Promise<MerchantIntent[]> {
  if (DEMO) return [];
  const query = status ? `?status=${encodeURIComponent(status)}` : '';
  return (await api<{ items: MerchantIntent[] }>(businessPath(businessId, `payment-intents${query}`))).items;
}
export async function createPaymentIntent(businessId: string, input: { amount: string; description?: string; merchantReference?: string; outletId?: string }): Promise<MerchantIntent> {
  if (DEMO) return { id: `demo-${Date.now()}`, reference: `PI-DEMO${Date.now()}`, status: 'CREATED', channel: 'DASHBOARD', amount: input.amount, amountMinor: input.amount, currency: 'TZS', description: input.description ?? null, merchantReference: input.merchantReference ?? null, outletId: input.outletId ?? null, checkoutUrl: '#', transactionId: null, expiresAt: new Date(Date.now() + 30 * 60_000).toISOString(), succeededAt: null, createdAt: new Date().toISOString() };
  return api<MerchantIntent>(businessPath(businessId, 'payment-intents'), { method: 'POST', body: input });
}
export async function cancelPaymentIntent(businessId: string, intentId: string): Promise<MerchantIntent> {
  if (DEMO) throw new ApiError('Cancellation is not persisted in demo mode.', 400, 'DEMO_ONLY');
  return api<MerchantIntent>(businessPath(businessId, `payment-intents/${encodeURIComponent(intentId)}/cancel`), { method: 'POST', body: {} });
}
export async function loadPaymentLinks(businessId: string): Promise<MerchantPaymentLink[]> {
  if (DEMO) return [];
  return (await api<{ items: MerchantPaymentLink[] }>(businessPath(businessId, 'payment-links'))).items;
}
export async function createMerchantPaymentLink(businessId: string, input: { title: string; amount?: string; singleUse?: boolean; expiresAt?: string }): Promise<MerchantPaymentLink> {
  if (DEMO) return { id: `demo-${Date.now()}`, title: input.title, amount: input.amount ?? null, singleUse: input.singleUse ?? false, isActive: true, expiresAt: input.expiresAt ?? null, url: `https://demo.surepesa.test/l/${Date.now()}`, createdAt: new Date().toISOString() };
  return api<MerchantPaymentLink>(businessPath(businessId, 'payment-links'), { method: 'POST', body: input });
}
export async function deactivatePaymentLink(businessId: string, linkId: string): Promise<void> {
  if (DEMO) return;
  await api(businessPath(businessId, `payment-links/${encodeURIComponent(linkId)}/deactivate`), { method: 'POST', body: {} });
}
export async function downloadMerchantTransactionsCsv(businessId: string, input: { from?: string; to?: string; basis?: 'posted' } = {}): Promise<void> {
  if (DEMO) throw new ApiError('CSV export is available when connected to the merchant test API.', 400, 'DEMO_ONLY');
  const token = await accessToken();
  if (!token) throw new ApiError('Please sign in', 401, 'SIGNED_OUT');
  const params = new URLSearchParams();
  if (input.from) params.set('from', input.from);
  if (input.to) params.set('to', input.to);
  if (input.basis) params.set('basis', input.basis);
  const query = params.toString();
  const res = await fetch(businessPath(businessId, `reports/transactions.csv${query ? `?${query}` : ''}`), { headers: { authorization: `Bearer ${token}` } });
  if (!res.ok) {
    const body = await res.json().catch(() => null);
    throw new ApiError(body?.error?.message ?? 'Could not export transactions', res.status, body?.error?.code);
  }
  const blob = await res.blob();
  const url = URL.createObjectURL(blob);
  const anchor = document.createElement('a');
  anchor.href = url;
  anchor.download = input.basis === 'posted' ? 'surepesa-collection-postings.csv' : 'surepesa-merchant-transactions.csv';
  anchor.click();
  URL.revokeObjectURL(url);
}
export interface MerchantReconciliation {
  day: string;
  mode: 'SIMULATED_LEDGER';
  bankStatementConnected: false;
  note: string;
  summary: { total: number; successful: number; pending: number; failed: number; reversed: number; escalated: number; needsReview: number; gross: string; refunds: string; net: string; walletBalance: string };
  items: {
    id: string; reference: string; type: string; status: string; direction: 'IN' | 'OUT';
    amount: string; fee: string; currency: string; description: string | null; provider: string | null;
    providerReference: string | null; railStatus: string | null; failureCode: string | null;
    paymentSource?: PaymentSource;
    createdAt: string; completedAt: string | null; refundedAmount: string; remainingRefundable: string; refundable: boolean;
    refunds: { id: string; reference: string; amount: string; createdAt: string }[];
    refundOf: { id: string; reference: string } | null; reversedBy: { id: string; reference: string } | null;
    reverses: { id: string; reference: string } | null; requiresReview: boolean; matchStatus: 'NOT_MATCHED';
  }[];
}

export async function loadMerchantReconciliation(businessId: string, day: string): Promise<MerchantReconciliation> {
  if (DEMO) return { day, mode: 'SIMULATED_LEDGER', bankStatementConnected: false, note: 'Demo data only. No bank statement is connected.', summary: { total: 0, successful: 0, pending: 0, failed: 0, reversed: 0, escalated: 0, needsReview: 0, gross: '0', refunds: '0', net: '0', walletBalance: '0' }, items: [] };
  return api<MerchantReconciliation>(businessPath(businessId, `reports/reconciliation?day=${encodeURIComponent(day)}`));
}
export async function loadMerchantSettlements(businessId: string): Promise<{ walletBalance: string; settlementMode: string; days: { day: string; gross: string; refunds: string; net: string; transactions: number }[] }> {
  if (DEMO) return { walletBalance: '0', settlementMode: 'SIMULATED', days: [] };
  return api(businessPath(businessId, 'reports/settlements'));
}

export async function loadMerchantPaymentSources(businessId: string, input: { from?: string; to?: string } = {}): Promise<MerchantPaymentSources> {
  if (DEMO) return demoPaymentSources(businessId, input);
  const params = new URLSearchParams();
  if (input.from) params.set('from', input.from);
  if (input.to) params.set('to', input.to);
  const query = params.toString();
  return api<MerchantPaymentSources>(businessPath(businessId, `reports/payment-sources${query ? `?${query}` : ''}`));
}
export async function loadMerchantApiKeys(businessId: string): Promise<{ items: MerchantApiKey[]; availableScopes: string[] }> {
  if (DEMO) return { items: [], availableScopes: ['payment_intents:read', 'payment_intents:write'] };
  return api(businessPath(businessId, 'api-keys'));
}
export async function createMerchantApiKey(businessId: string, input: { name: string; scopes: string[] }): Promise<MerchantApiKey & { key: string }> {
  if (DEMO) return { id: `demo-${Date.now()}`, name: input.name, prefix: 'spk_test_demo', scopes: input.scopes, environment: 'SANDBOX', lastUsedAt: null, revokedAt: null, createdAt: new Date().toISOString(), key: 'spk_test_demo.secret-demo' };
  return api(businessPath(businessId, 'api-keys'), { method: 'POST', body: input });
}
export async function revokeMerchantApiKey(businessId: string, keyId: string): Promise<void> {
  if (DEMO) return;
  await api(businessPath(businessId, `api-keys/${encodeURIComponent(keyId)}/revoke`), { method: 'POST', body: {} });
}
export async function loadMerchantWebhooks(businessId: string): Promise<{ items: MerchantWebhook[]; availableEvents: string[] }> {
  if (DEMO) return { items: [], availableEvents: ['payment_intent.succeeded', 'payment_intent.failed', 'payment_intent.expired', 'payment_intent.cancelled'] };
  return api(businessPath(businessId, 'webhooks'));
}
export async function createMerchantWebhook(businessId: string, input: { url: string; events: string[] }): Promise<MerchantWebhook & { secret: string }> {
  if (DEMO) return { id: `demo-${Date.now()}`, url: input.url, events: input.events, isActive: true, createdAt: new Date().toISOString(), secret: 'whsec_test_demo' };
  return api(businessPath(businessId, 'webhooks'), { method: 'POST', body: input });
}
export async function disableMerchantWebhook(businessId: string, endpointId: string): Promise<void> {
  if (DEMO) return;
  await api(businessPath(businessId, `webhooks/${encodeURIComponent(endpointId)}/disable`), { method: 'POST', body: {} });
}

export interface BusinessVerification {
  id: string; legalName: string; registrationNo: string | null; tin: string | null; kycStatus: string; isActive: boolean;
  submission: { id: string; status: string; submittedAt: string; reviewedAt: string | null; rejectionReason: string | null; documents: { id: string; type: string }[] } | null;
}
export async function loadBusinessVerification(id: string): Promise<BusinessVerification> {
  if (DEMO) throw new ApiError('Verification requires a real test account.', 400, 'DEMO_ONLY');
  return api('/v1/merchant/businesses/'+encodeURIComponent(id)+'/verification');
}
export async function saveBusinessIdentifier(id: string, input: { registrationNo?: string; tin?: string }) {
  if (DEMO) throw new ApiError('Verification requires a real test account.', 400, 'DEMO_ONLY');
  return api('/v1/merchant/businesses/'+encodeURIComponent(id), { method: 'PATCH', body: input });
}
export async function submitBusinessVerification(id: string, type: 'BUSINESS_REGISTRATION' | 'TIN_CERTIFICATE', file: File) {
  if (DEMO) throw new ApiError('Verification requires a real test account.', 400, 'DEMO_ONLY');
  const token = await accessToken();
  if (!token) throw new ApiError('Please sign in', 401, 'SIGNED_OUT');
  const res = await fetch('/v1/merchant/businesses/'+encodeURIComponent(id)+'/verification?type='+type, { method: 'POST', headers: { authorization: 'Bearer '+token, 'content-type': file.type }, body: file });
  const result = await res.json().catch(()=>null);
  if (!res.ok) throw new ApiError(result?.error?.message ?? 'Document submission failed', res.status, result?.error?.code);
  return result;
}

// ─────────────────────── SurePesa Diner (restaurant table ordering) ───────────────────────

export type DinerOrderStatus = 'PLACED' | 'CONFIRMED' | 'SERVED' | 'PAID' | 'CANCELLED';
export interface DinerMenuItem { id: string; name: string; description: string | null; category: string; price: string; currency: string; imageUrl: string | null; isAvailable: boolean; sortOrder: number }
export interface DinerTable { id: string; label: string; isActive: boolean; qrToken: string; url: string; createdAt: string }
export interface DinerOrder {
  id: string; reference: string; status: DinerOrderStatus; table: { id: string; label: string };
  items: { menuItemId: string; name: string; quantity: number; unitPrice: string; lineTotal: string }[];
  note: string | null; total: string; currency: string; estimateMinutes: number | null; serverNow: string; readyBy: string | null;
  placedAt: string; confirmedAt: string | null; servedAt: string | null; paidAt: string | null; cancelledAt: string | null; cancelReason: string | null;
  bill: { reference: string; status: string } | null;
}

export async function loadDinerMenu(businessId: string): Promise<DinerMenuItem[]> {
  if (DEMO) return [];
  return (await api<{ items: DinerMenuItem[] }>(businessPath(businessId, 'diner/menu'))).items;
}
export async function createDinerMenuItem(businessId: string, input: { name: string; category: string; price: string; description?: string; imageUrl?: string }): Promise<DinerMenuItem> {
  return api<DinerMenuItem>(businessPath(businessId, 'diner/menu'), { method: 'POST', body: input });
}
export async function updateDinerMenuItem(businessId: string, itemId: string, input: Partial<{ name: string; category: string; price: string; description: string | null; isAvailable: boolean }>): Promise<DinerMenuItem> {
  return api<DinerMenuItem>(businessPath(businessId, `diner/menu/${encodeURIComponent(itemId)}`), { method: 'PATCH', body: input });
}
export async function addDinerSampleMenu(businessId: string): Promise<DinerMenuItem[]> {
  return (await api<{ items: DinerMenuItem[] }>(businessPath(businessId, 'diner/menu/sample'), { method: 'POST', body: {} })).items;
}
export async function loadDinerTables(businessId: string): Promise<DinerTable[]> {
  if (DEMO) return [];
  return (await api<{ items: DinerTable[] }>(businessPath(businessId, 'diner/tables'))).items;
}
export async function createDinerTable(businessId: string, label: string): Promise<DinerTable> {
  return api<DinerTable>(businessPath(businessId, 'diner/tables'), { method: 'POST', body: { label } });
}
export async function setDinerTableActive(businessId: string, tableId: string, isActive: boolean): Promise<DinerTable> {
  return api<DinerTable>(businessPath(businessId, `diner/tables/${encodeURIComponent(tableId)}`), { method: 'PATCH', body: { isActive } });
}
export async function loadDinerOrders(businessId: string): Promise<{ serverNow: string; items: DinerOrder[] }> {
  if (DEMO) return { serverNow: new Date().toISOString(), items: [] };
  return api<{ serverNow: string; items: DinerOrder[] }>(businessPath(businessId, 'diner/orders'));
}
export async function dinerOrderAction(businessId: string, orderId: string, action: 'confirm' | 'serve' | 'cancel', body: Record<string, unknown> = {}): Promise<DinerOrder> {
  return api<DinerOrder>(businessPath(businessId, `diner/orders/${encodeURIComponent(orderId)}/${action}`), { method: 'POST', body });
}

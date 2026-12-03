import { createHmac, timingSafeEqual } from 'node:crypto';
import { AccountLookup, InvalidCallbackError, PaymentProvider, ProviderCallback, ProviderResult, ProviderStatus, StatusQuery } from './payment-provider';

type Json = Record<string, unknown>;
const record = (v: unknown): Json => v && typeof v === 'object' ? v as Json : {};
const statusMap = (value: unknown): ProviderStatus => {
  const s = String(value ?? '').toLowerCase();
  if (['completed', 'success', 'successful'].includes(s)) return 'SUCCESS';
  if (['failed', 'rejected', 'cancelled', 'expired'].includes(s)) return 'FAILED';
  if (['processing', 'pending', 'waiting', 'pending_approval'].includes(s)) return 'PENDING';
  return 'AMBIGUOUS';
};

/** PayIn adapter based on its documented v1 API. It makes no account-lookup assumption. */
export class PayinProvider implements PaymentProvider {
  readonly name = 'PAYIN';
  constructor(private readonly baseUrl: string, private readonly apiKey: string, private readonly apiSecret: string, private readonly webhookSecret: string) {}

  async collect(req: { reference: string; amount: bigint; currency: string; accountNumber: string; description?: string }): Promise<ProviderResult> {
    return this.post('/collection', { phone: req.accountNumber.replace(/^\+/, ''), amount: Number(req.amount) / 100, currency: req.currency, reference: req.reference, description: req.description }, req.reference);
  }
  async payout(req: { reference: string; amount: bigint; currency: string; accountNumber: string; description?: string }): Promise<ProviderResult> {
    return this.post('/disbursement', { phone: req.accountNumber.replace(/^\+/, ''), amount: Number(req.amount) / 100, currency: req.currency, reference: req.reference, description: req.description }, req.reference);
  }
  async queryStatus(q: StatusQuery): Promise<ProviderResult> {
    const response = await fetch(`${this.baseUrl.replace(/\/$/, '')}/status/${encodeURIComponent(q.providerReference || q.reference)}`, { headers: this.headers() });
    return this.mapResponse(response);
  }
  async lookupAccount(_accountNumber: string): Promise<AccountLookup> { return { accountName: null, valid: false }; }

  parseCallback(rawBody: Buffer, headers: Record<string, string | string[] | undefined>): ProviderCallback {
    const header = (name: string) => { const v = headers[name]; return Array.isArray(v) ? v[0] : v; };
    const signature = header('x-payin-signature'); const timestamp = header('x-payin-timestamp');
    if (!signature || !timestamp || !/^\d+$/.test(timestamp)) throw new InvalidCallbackError('Missing or malformed PayIn signature headers');
    if (Math.abs(Date.now() / 1000 - Number(timestamp)) > 300) throw new InvalidCallbackError('PayIn callback timestamp outside tolerance');
    const expected = Buffer.from(createHmac('sha256', this.webhookSecret).update(`${timestamp}.`).update(rawBody).digest('hex'), 'hex');
    const given = Buffer.from(signature, 'hex');
    if (expected.length !== given.length || !timingSafeEqual(expected, given)) throw new InvalidCallbackError('PayIn callback signature mismatch');
    let body: Json;
    try { body = record(JSON.parse(rawBody.toString('utf8'))); } catch { throw new InvalidCallbackError('PayIn callback is not JSON'); }
    const reference = String(body.external_ref ?? body.reference ?? body.request_ref ?? '');
    const eventId = String(body.event_id ?? `${body.event ?? 'payin'}:${body.request_ref ?? reference}:${body.status ?? ''}`);
    if (!reference || !eventId) throw new InvalidCallbackError('PayIn callback is missing reference');
    return { eventId, reference, providerReference: typeof body.request_ref === 'string' ? body.request_ref : undefined, status: statusMap(body.status), failureReason: typeof body.error === 'string' ? body.error : undefined };
  }

  private headers() { return { 'content-type': 'application/json', 'x-api-key': this.apiKey, 'x-api-secret': this.apiSecret }; }
  private async post(path: string, body: Json, idempotencyKey: string): Promise<ProviderResult> {
    const response = await fetch(`${this.baseUrl.replace(/\/$/, '')}${path}`, { method: 'POST', headers: { ...this.headers(), 'x-idempotency-key': idempotencyKey }, body: JSON.stringify(body) });
    return this.mapResponse(response);
  }
  private async mapResponse(response: Response): Promise<ProviderResult> {
    const body = record(await response.json().catch(() => ({})));
    if (!response.ok || body.success === false) return { status: response.status >= 500 || response.status === 429 ? 'AMBIGUOUS' : 'FAILED', failureCode: String(body.error ?? response.status), failureReason: typeof body.message === 'string' ? body.message : 'PayIn request failed', raw: body };
    return { status: statusMap(body.status), providerReference: typeof body.request_ref === 'string' ? body.request_ref : undefined, failureReason: typeof body.error === 'string' ? body.error : undefined, raw: body };
  }
}

import { env } from '../config/env';
import { AppError } from '../lib/errors';
import { ProviderResult, ProviderStatus, StatusQuery } from './payment-provider';

type Json = Record<string, any>;
const obj = (value: unknown): Json => value && typeof value === 'object' ? value as Json : {};

/** Reloadly Airtime API adapter. Sandbox is the default until production is explicitly configured. */
export class ReloadlyAirtimeProvider {
  readonly name = 'RELOADLY_AIRTIME';
  private token?: string;
  private tokenExpiresAt = 0;

  constructor(
    private readonly clientId: string,
    private readonly clientSecret: string,
    private readonly authUrl: string,
    private readonly baseUrl: string,
  ) {}

  async detectOperator(phone: string): Promise<Json> {
    const number = phone.replace(/^\+?255/, '');
    const response = await this.request(`/operators/auto-detect/phone/${encodeURIComponent(number)}/countries/TZ?suggestedAmounts=true`);
    if (!response.ok) throw new AppError('AIRTIME_OPERATOR_NOT_FOUND', 'Could not identify the mobile network for this number', 422);
    const operator = obj(await response.json());
    if (!operator.operatorId && !operator.id) throw new AppError('AIRTIME_OPERATOR_NOT_FOUND', 'This number is not supported for airtime', 422);
    return operator;
  }

  async topup(input: { reference: string; operatorId: number; amount: string; phone: string }): Promise<ProviderResult> {
    const response = await this.request('/topups-async', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        operatorId: input.operatorId,
        amount: input.amount,
        useLocalAmount: true,
        customIdentifier: input.reference,
        recipientPhone: { countryCode: 'TZ', number: input.phone.replace(/^\+?255/, '') },
      }),
    });
    const body = obj(await response.json().catch(() => ({})));
    if (!response.ok) {
      return { status: response.status >= 500 || response.status === 429 ? 'AMBIGUOUS' : 'FAILED', failureCode: String(body.code ?? response.status), failureReason: String(body.message ?? 'Airtime provider rejected the request'), raw: body };
    }
    const id = body.transactionId;
    return { status: id == null ? 'AMBIGUOUS' : 'PENDING', providerReference: id == null ? undefined : String(id), raw: body };
  }

  async queryStatus(query: StatusQuery): Promise<ProviderResult> {
    if (!query.providerReference || !/^\d+$/.test(query.providerReference)) {
      return { status: 'AMBIGUOUS', failureReason: 'The provider has not returned a status reference; manual reconciliation is required' };
    }
    const response = await this.request(`/topups/${encodeURIComponent(query.providerReference)}/status`);
    const body = obj(await response.json().catch(() => ({})));
    // A status endpoint error does not prove that the original top-up failed. Keep funds held.
    if (!response.ok) return { status: 'AMBIGUOUS', failureCode: String(body.code ?? response.status), failureReason: String(body.message ?? 'Could not check airtime status'), raw: body };
    const detail = obj(body.transaction);
    const status = String(detail.status ?? body.status ?? '').toUpperCase();
    const mapped: ProviderStatus = ['SUCCESSFUL', 'SUCCESS'].includes(status) ? 'SUCCESS'
      : ['FAILED', 'DECLINED', 'CANCELLED'].includes(status) ? 'FAILED'
      : ['PENDING', 'PROCESSING', 'UNDER_PROCESSING'].includes(status) ? 'PENDING' : 'AMBIGUOUS';
    return { status: mapped, providerReference: String(detail.transactionId ?? query.providerReference), failureReason: typeof body.message === 'string' ? body.message : undefined, raw: body };
  }

  private async request(path: string, init: RequestInit = {}): Promise<Response> {
    const response = await fetch(`${this.baseUrl.replace(/\/$/, '')}${path}`, {
      ...init,
      headers: { accept: 'application/com.reloadly.topups-v1+json', authorization: `Bearer ${await this.accessToken()}`, ...init.headers },
    });
    return response;
  }

  private async accessToken(): Promise<string> {
    if (this.token && Date.now() < this.tokenExpiresAt - 30_000) return this.token;
    const response = await fetch(this.authUrl, {
      method: 'POST', headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ client_id: this.clientId, client_secret: this.clientSecret, grant_type: 'client_credentials', audience: this.baseUrl }),
    });
    const body = obj(await response.json().catch(() => ({})));
    if (!response.ok || typeof body.access_token !== 'string') throw new AppError('AIRTIME_PROVIDER_UNAVAILABLE', 'Could not authenticate with the airtime provider', 503);
    this.token = body.access_token;
    this.tokenExpiresAt = Date.now() + Number(body.expires_in ?? 3600) * 1000;
    return this.token;
  }
}

export const reloadlyAirtimeProvider = env.RELOADLY_CLIENT_ID && env.RELOADLY_CLIENT_SECRET
  ? new ReloadlyAirtimeProvider(env.RELOADLY_CLIENT_ID, env.RELOADLY_CLIENT_SECRET, env.RELOADLY_AUTH_URL, env.RELOADLY_AIRTIME_BASE_URL)
  : undefined;

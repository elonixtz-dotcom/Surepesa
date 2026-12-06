import { createHmac } from 'node:crypto';
import { describe, expect, it, vi } from 'vitest';
import { PayinProvider } from '../src/providers/payin.provider';

const provider = new PayinProvider('https://sandbox.example/api/v1', 'key', 'secret', 'webhook-secret');

describe('PayIn provider adapter', () => {
  it('uses documented collection path, headers and idempotency key', async () => {
    const fetchMock = vi.spyOn(globalThis, 'fetch').mockResolvedValue(new Response(JSON.stringify({ success: true, request_ref: 'PAY123', status: 'processing' }), { status: 201 }));
    try {
      const result = await provider.collect({ reference: 'SP-1', amount: 250000n, currency: 'TZS', accountNumber: '+255712345678' });
      expect(result.status).toBe('PENDING');
      expect(result.providerReference).toBe('PAY123');
      const call = fetchMock.mock.calls[0]!;
      expect(call[0]).toBe('https://sandbox.example/api/v1/collection');
      const init = call[1]!;
      expect((init.headers as Record<string, string>)['x-idempotency-key']).toBe('SP-1');
      // SurePesa stores TZS in cents; PayIn takes whole shillings.
      expect(JSON.parse(String(init.body))).toMatchObject({ phone: '255712345678', amount: 2500, currency: 'TZS', reference: 'SP-1' });
    } finally { fetchMock.mockRestore(); }
  });

  it('verifies PayIn raw-body HMAC and normalizes the callback', () => {
    const timestamp = String(Math.floor(Date.now() / 1000));
    const body = Buffer.from(JSON.stringify({ event: 'payin.completed', request_ref: 'PAY123', external_ref: 'SP-1', status: 'completed' }));
    const signature = createHmac('sha256', 'webhook-secret').update(`${timestamp}.`).update(body).digest('hex');
    expect(provider.parseCallback(body, { 'x-payin-timestamp': timestamp, 'x-payin-signature': signature })).toMatchObject({
      eventId: 'payin.completed:PAY123:completed', reference: 'SP-1', providerReference: 'PAY123', status: 'SUCCESS',
    });
    expect(() => provider.parseCallback(body, { 'x-payin-timestamp': timestamp, 'x-payin-signature': '0'.repeat(64) })).toThrow(/signature mismatch/);
  });
});

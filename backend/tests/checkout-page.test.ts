import { afterAll, beforeAll, describe, expect, it } from 'vitest';
import type { Server } from 'node:http';
import type { AddressInfo } from 'node:net';
import { createApp } from '../src/app';
import { newCheckoutToken } from '../src/lib/reference';

// The hosted checkout pages are static shells (data comes from /v1/checkout), so no database.
describe('hosted checkout pages', () => {
  let server: Server;
  let base = '';
  beforeAll(async () => {
    server = createApp().listen(0, '127.0.0.1');
    await new Promise<void>((r) => server.once('listening', () => r()));
    base = `http://127.0.0.1:${(server.address() as AddressInfo).port}`;
  });
  afterAll(() => new Promise<void>((r) => server.close(() => r())));

  it('serves a payment intent page for a real checkout token', async () => {
    const token = newCheckoutToken();
    const res = await fetch(`${base}/checkout/${token}`);
    expect(res.status).toBe(200);
    expect(res.headers.get('content-type')).toContain('text/html');
    expect(res.headers.get('cache-control')).toBe('no-store');
    const html = await res.text();
    expect(html).toContain('data-mode="intent"');
    expect(html).toContain(`data-token="${token}"`);
  });

  it('serves a payment link page under /l/', async () => {
    const res = await fetch(`${base}/checkout/l/${newCheckoutToken()}`);
    expect(res.status).toBe(200);
    expect(await res.text()).toContain('data-mode="link"');
  });

  it('rejects tokens that could inject markup', async () => {
    const res = await fetch(`${base}/checkout/${encodeURIComponent('"><script>x</script>')}`);
    expect(res.status).toBe(404);
  });

  it('serves its script and styles from the same origin, so the default CSP holds', async () => {
    const js = await fetch(`${base}/checkout/assets/checkout.js`);
    const css = await fetch(`${base}/checkout/assets/checkout.css`);
    expect(js.headers.get('content-type')).toContain('javascript');
    expect(css.headers.get('content-type')).toContain('text/css');
    expect(js.headers.get('content-security-policy') ?? '').toContain("script-src 'self'");
  });
});

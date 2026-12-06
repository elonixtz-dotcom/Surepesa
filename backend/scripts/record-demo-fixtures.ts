/**
 * Records real API responses for the customer app's demo mode (mobile/lib/demo).
 *
 * Runs the real API in-process against a TEST database branch with synthetic users. Sign-in
 * is the only stand-in: a local JWKS server plays Neon Auth, so the API verifies tokens
 * exactly as it does in production, with no code changes or mocks.
 *
 *   DATABASE_URL=<test branch> DIRECT_URL=<test branch> npx tsx scripts/record-demo-fixtures.ts
 *
 * Refuses to run against a database host listed in DEMO_FORBIDDEN_DB_HOSTS (the live branches).
 * Writes mobile/lib/demo/demo_fixtures.dart.
 */
import { createServer, Server } from 'node:http';
import { AddressInfo } from 'node:net';
import { randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';
import { resolve } from 'node:path';

const FORBIDDEN = (process.env.DEMO_FORBIDDEN_DB_HOSTS ?? 'ep-misty-sunset,ep-ancient-butterfly').split(',');

type Recorded = { method: string; path: string; status: number; body: unknown };

async function main() {
  const dbUrl = process.env.DATABASE_URL ?? '';
  if (!dbUrl || FORBIDDEN.some((h) => h && dbUrl.includes(h))) {
    throw new Error('Set DATABASE_URL to a TEST branch; live database hosts are refused.');
  }

  const jose = await import('jose');
  const { publicKey, privateKey } = await jose.generateKeyPair('EdDSA', { crv: 'Ed25519', extractable: true });
  const jwk = { ...(await jose.exportJWK(publicKey)), kid: 'demo', alg: 'EdDSA', use: 'sig' };
  const jwksServer: Server = createServer((_req, res) => {
    res.setHeader('content-type', 'application/json');
    res.end(JSON.stringify({ keys: [jwk] }));
  });
  await new Promise<void>((r) => jwksServer.listen(0, '127.0.0.1', r));
  const origin = `http://127.0.0.1:${(jwksServer.address() as AddressInfo).port}`;
  process.env.NEON_AUTH_BASE_URL = `${origin}/neondb/auth`;
  process.env.NEON_AUTH_JWKS_URL = `${origin}/neondb/auth/.well-known/jwks.json`;
  process.env.FEATURE_CARDS = 'true';
  process.env.NODE_ENV = 'development';

  const { createApp } = await import('../src/app.js');
  const { prisma } = await import('../src/lib/prisma.js');
  const app = createApp();
  const apiServer = app.listen(0, '127.0.0.1');
  await new Promise<void>((r) => apiServer.once('listening', () => r()));
  const api = `http://127.0.0.1:${(apiServer.address() as AddressInfo).port}`;

  const token = (sub: string, email: string) =>
    new jose.SignJWT({ email, name: email.split('@')[0], emailVerified: true })
      .setProtectedHeader({ alg: 'EdDSA', kid: 'demo' })
      .setSubject(sub)
      .setIssuer(origin)
      .setAudience(origin)
      .setIssuedAt()
      .setExpirationTime('1h')
      .sign(privateKey);

  const recorded: Recorded[] = [];
  const call = async (jwt: string, method: string, path: string, body?: unknown, record = true) => {
    const res = await fetch(`${api}${path}`, {
      method,
      headers: {
        authorization: `Bearer ${jwt}`,
        'content-type': 'application/json',
        'idempotency-key': randomUUID(),
      },
      body: body === undefined ? undefined : JSON.stringify(body),
      signal: AbortSignal.timeout(30_000),
    });
    if (process.env.DEMO_VERBOSE) console.log(`  ${res.status} ${method} ${path}`);
    const text = await res.text();
    const json = text ? JSON.parse(text) : {};
    if (res.status >= 400 && res.status !== 422) {
      console.warn(`  ${method} ${path} -> ${res.status} ${text.slice(0, 160)}`);
    }
    if (record) recorded.push({ method, path, status: res.status, body: json });
    return json as Record<string, any>;
  };

  try {
    const stamp = Date.now().toString().slice(-6);
    const amina = await token(`demo-amina-${stamp}`, `amina.demo.${stamp}@example.test`);
    const baraka = await token(`demo-baraka-${stamp}`, `baraka.demo.${stamp}@example.test`);
    const phoneA = `+2557${1}${stamp}${Math.floor(Math.random() * 10)}`;
    const phoneB = `+2557${5}${stamp}${Math.floor(Math.random() * 10)}`;
    const PIN = '2580';

    // Two synthetic customers, onboarded with PINs; Amina is the demo user.
    for (const [jwt, first, last, phone] of [
      [amina, 'Amina', 'Mushi', phoneA],
      [baraka, 'Baraka', 'Mollel', phoneB],
    ] as const) {
      await call(jwt, 'GET', '/v1/me', undefined, false);
      await call(jwt, 'POST', '/v1/me/onboarding', { firstName: first, lastName: last, phoneNumber: phone }, false);
      await call(jwt, 'PUT', '/v1/me/pin', { pin: PIN }, false);
    }
    await prisma.user.updateMany({
      where: { phoneNumber: { in: [phoneA, phoneB] } },
      data: { kycStatus: 'APPROVED', kycTier: 'TIER_2' },
    });

    const method = await call(amina, 'POST', '/v1/payment-methods', { provider: 'MPESA_TZ', phoneNumber: phoneA, label: 'My M-Pesa' });
    await call(amina, 'POST', '/v1/payments/deposit', { paymentMethodId: method.id, amount: '850000' });
    await call(amina, 'POST', '/v1/payments/send', { recipientPhone: phoneB, amount: '25000', pin: PIN, description: 'Lunch money' });
    await call(baraka, 'POST', '/v1/payments/send', { recipientPhone: phoneA, amount: '12000', pin: PIN, description: 'Bus fare back' }, false);
    await call(amina, 'POST', '/v1/payments/merchant', { merchantCode: 'SPBDSTV01', amount: '4500', pin: PIN });

    // Bills: inquiry, payment, saved bill.
    const billers = await call(amina, 'GET', '/v1/bills/billers');
    const luku = (billers.items ?? billers.billers ?? []).find?.((b: any) => b.code === 'LUKU');
    const inquiry = await call(amina, 'POST', '/v1/bills/inquiries', { billerCode: 'LUKU', reference: '01234567891' });
    if (inquiry.id) await call(amina, 'POST', '/v1/bills/payments', { inquiryId: inquiry.id, amount: inquiry.amountType === 'FIXED' ? undefined : '20000', pin: PIN });
    await call(amina, 'POST', '/v1/bills/saved', { billerCode: 'LUKU', reference: '01234567891', nickname: 'Home meter' });
    await call(amina, 'POST', '/v1/bills/inquiries', { billerCode: 'GEPG', reference: '991234567890' });
    void luku;

    // Virtual card: issue with a load, then a simulated online purchase.
    const issued = await call(amina, 'POST', '/v1/cards', { nickname: 'Online shopping', pin: PIN, initialLoad: '60000' });
    const card = issued.card ?? issued;
    if (card.id) {
      await call(amina, 'POST', `/v1/cards/${card.id}/test-purchase`, { amount: '18500', merchantName: 'Netflix' });
      await call(amina, 'GET', `/v1/cards/${card.id}`);
      await call(amina, 'GET', `/v1/cards/${card.id}/load-quote?amount=10000`);
    }

    // PushBill: Amina asks Baraka to pay a merchant; Baraka sends one back.
    const pb = await call(amina, 'POST', '/v1/pushbills', {
      destinationKind: 'MERCHANT_CODE', destination: 'SPBDAWA01', payerPhone: phoneB, amount: '35000', note: 'Water bill for March', mode: 'STANDARD',
    });
    if (pb.id) await call(amina, 'GET', `/v1/pushbills/${pb.id}`);
    const incoming = await call(baraka, 'POST', '/v1/pushbills', {
      destinationKind: 'MERCHANT_CODE', destination: 'SPBGEPG01', payerPhone: phoneA, amount: '15000', note: 'School contribution', mode: 'STANDARD',
    }, false);
    if (incoming.id) await call(amina, 'GET', `/v1/pushbills/${incoming.id}`);

    // Circles: a family circle with a goal and a confirmed contribution.
    const circle = await call(amina, 'POST', '/v1/circles', { name: 'Mushi family', type: 'FAMILY', purpose: 'School fees and the December trip', targetAmount: '3000000' });
    if (circle.id) {
      const goal = await call(amina, 'POST', `/v1/circles/${circle.id}/goals`, { title: 'January school fees', targetAmount: '1200000', frequency: 'MONTHLY' });
      await call(amina, 'POST', `/v1/circles/${circle.id}/invitations`, { inviteePhone: phoneB });
      await call(amina, 'POST', `/v1/circles/${circle.id}/contributions`, { goalId: goal.id, amount: '150000', note: 'First instalment' });
      for (const p of ['', '/progress', '/contributions']) await call(amina, 'GET', `/v1/circles/${circle.id}${p}`);
    }

    // Everything the app reads on its main screens.
    for (const p of [
      '/v1/me', '/v1/me/notifications', '/v1/transactions', '/v1/payment-methods', '/v1/cards', '/v1/bills/billers', '/v1/bills/saved',
      '/v1/pushbills', '/v1/pushbills/incoming', '/v1/circles', '/v1/circles/invitations', '/v1/kyc/status',
    ]) await call(amina, 'GET', p);
    const txns = await call(amina, 'GET', '/v1/transactions');
    for (const t of (txns.items ?? []).slice(0, 8)) await call(amina, 'GET', `/v1/transactions/${t.reference}`);

    // Quotes and a PIN check, so the pay flows can complete in the demo.
    await call(amina, 'POST', '/v1/me/pin/verify', { pin: PIN });
    await call(amina, 'POST', '/v1/payments/quote', { type: 'P2P_TRANSFER', recipientPhone: phoneB, amount: '10000' });
    await call(amina, 'POST', '/v1/payments/quote', { type: 'MERCHANT_PAYMENT', merchantCode: 'SPBDSTV01', amount: '10000' });
    await call(amina, 'POST', '/v1/payments/quote', { type: 'MOBILE_PAYOUT', recipientPhone: '+255754000111', amount: '10000' });
    await call(amina, 'POST', '/v1/payments/quote', { type: 'WITHDRAWAL', paymentMethodId: method.id, amount: '10000' });
    await call(amina, 'POST', '/v1/payments/quote', { type: 'DEPOSIT', paymentMethodId: method.id, amount: '10000' });

    // The demo user's phone stands in for a fixed, obviously fake number in the app.
    const out = JSON.stringify(recorded, null, 0)
      .split(phoneA).join('+255712000001')
      .split(phoneB).join('+255754000002');
    const target = resolve(__dirname, '../../mobile/lib/demo/demo_fixtures.dart');
    writeFileSync(
      target,
      `// GENERATED by backend/scripts/record-demo-fixtures.ts from a TEST database. Synthetic data only.\n` +
        `// ignore_for_file: lines_longer_than_80_chars\n\nconst demoFixturesJson = r'''${out}''';\n`,
    );
    console.log(`Recorded ${recorded.length} responses -> ${target}`);
  } finally {
    apiServer.close();
    jwksServer.close();
    await prisma.$disconnect();
  }
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});

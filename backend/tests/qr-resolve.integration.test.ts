import { afterAll, describe, expect, it } from 'vitest';
import { randomUUID } from 'node:crypto';
import { prisma } from '../src/lib/prisma';
import { newQrToken } from '../src/lib/reference';
import { DEFAULT_MCC, encodeTanqr } from '../src/lib/tanqr';
import { deposit } from '../src/services/payment.service';
import { resolveScannedCode } from '../src/services/qr-resolve.service';
import { createIntent, payIntentWithWallet } from '../src/modules/gateway/gateway.service';
import { setPin } from '../src/services/pin.service';

/** Scan to pay: every SurePesa code the camera can meet, against a real database. */
const hasDb = Boolean(process.env.DATABASE_URL);
const TZS = (major: number) => BigInt(major) * 100n;
const phone = () => `+2557${String(Math.floor(Math.random() * 1e8)).padStart(8, '0')}`;

async function customer(majorTzs = 0) {
  const user = await prisma.user.create({
    data: {
      phoneNumber: phone(),
      status: 'ACTIVE',
      kycStatus: 'APPROVED',
      kycTier: 'TIER_2',
      paymentMethods: {
        create: { type: 'MOBILE_MONEY', provider: 'SIMULATED', accountNumber: `07${randomUUID().slice(0, 4)}6789`, maskedNumber: '07** *** 789', status: 'VERIFIED' },
      },
    },
    include: { paymentMethods: true },
  });
  if (majorTzs > 0) {
    await deposit({ userId: user.id, paymentMethodId: user.paymentMethods[0]!.id, amount: TZS(majorTzs), idempotencyKey: randomUUID() });
  }
  return user;
}

async function shop() {
  const owner = await customer();
  return prisma.business.create({
    data: { ownerId: owner.id, merchantCode: `SPS${Math.floor(Math.random() * 1e7)}`, legalName: 'Scan Test Ltd', tradingName: 'Scan Test Shop' },
  });
}

const tanqr = (merchantCode: string, referenceLabel?: string, amount?: string) =>
  encodeTanqr({
    type: referenceLabel ? 'DYNAMIC' : 'STATIC',
    merchantCode,
    merchantName: 'Scan Test Shop',
    merchantCity: 'Dar es Salaam',
    mcc: DEFAULT_MCC,
    amount: amount ?? (referenceLabel ? '1' : undefined),
    additionalData: referenceLabel ? { referenceLabel } : undefined,
  });

describe.skipIf(!hasDb)('scan to pay: reading QR codes (database)', () => {
  afterAll(async () => {
    await prisma.$disconnect();
  });

  it('reads a customer code as a person, and refuses your own code', async () => {
    const me = await customer();
    const other = await customer();
    await expect(resolveScannedCode(`surepesa:pay:${other.phoneNumber}`, me.id)).resolves.toEqual({ kind: 'PERSON', phone: other.phoneNumber });
    await expect(resolveScannedCode(`surepesa:pay:${me.phoneNumber}`, me.id)).rejects.toMatchObject({ code: 'QR_IS_YOURS' });
  });

  it('reads a static merchant code with the name from the database, amount left to the customer', async () => {
    const me = await customer();
    const s = await shop();
    const result = await resolveScannedCode(tanqr(s.merchantCode), me.id);
    expect(result).toMatchObject({ kind: 'MERCHANT', merchantCode: s.merchantCode, merchantName: 'Scan Test Shop', amount: null, qrToken: null });
  });

  it('reads a one-off amount code with the amount from the database, not from the scanned text', async () => {
    const me = await customer();
    const s = await shop();
    const qr = await prisma.qrCode.create({
      data: { businessId: s.id, type: 'DYNAMIC', token: newQrToken(), amount: TZS(7_500), expiresAt: new Date(Date.now() + 600_000) },
    });
    // The printed amount says 1; the database says 7,500. The database wins.
    const result = await resolveScannedCode(tanqr(s.merchantCode, qr.token, '1'), me.id);
    expect(result).toMatchObject({ kind: 'MERCHANT', amount: '7500.00', qrToken: qr.token });

    await prisma.qrCode.update({ where: { id: qr.id }, data: { usedAt: new Date() } });
    await expect(resolveScannedCode(tanqr(s.merchantCode, qr.token), me.id)).rejects.toMatchObject({ code: 'QR_ALREADY_USED' });
  });

  it('reads a POS payment request, pays it once, then reports it as paid', async () => {
    const me = await customer(40_000);
    await setPin(me.id, '2580');
    const s = await shop();
    const intent = await createIntent({ businessId: s.id, amount: TZS(12_000), channel: 'DASHBOARD', description: 'Table 4' });
    const code = tanqr(s.merchantCode, intent.checkoutToken, '12000');

    const result = await resolveScannedCode(code, me.id);
    expect(result).toMatchObject({ kind: 'PAYMENT_REQUEST', checkoutToken: intent.checkoutToken, amount: '12000.00', description: 'Table 4' });

    await payIntentWithWallet(me.id, intent.checkoutToken, '2580');
    await expect(resolveScannedCode(code, me.id)).rejects.toMatchObject({ code: 'QR_ALREADY_USED' });
  }, 180_000);

  it('refuses codes it cannot trust or pay', async () => {
    const me = await customer();
    const s = await shop();
    const good = tanqr(s.merchantCode);
    const damaged = good.slice(0, -1) + (good.endsWith('0') ? '1' : '0');
    await expect(resolveScannedCode(damaged, me.id)).rejects.toMatchObject({ code: 'QR_DAMAGED' });
    await expect(resolveScannedCode('https://example.com/not-a-payment', me.id)).rejects.toMatchObject({ code: 'QR_NOT_SUPPORTED' });
    // A code for a merchant whose token belongs to a different shop is refused.
    const other = await shop();
    const intent = await createIntent({ businessId: other.id, amount: TZS(1_000), channel: 'DASHBOARD' });
    await expect(resolveScannedCode(tanqr(s.merchantCode, intent.checkoutToken), me.id)).rejects.toMatchObject({ code: 'QR_NOT_SUPPORTED' });
  });
});

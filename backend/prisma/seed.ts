import { PrismaClient } from '@prisma/client';
import { systemWalletCode } from '../src/services/wallet.service';

/**
 * Reference data the ledger needs: currencies, system wallets and a starting FX rate.
 * Safe to run repeatedly.
 */
const prisma = new PrismaClient();

const CURRENCIES = [
  { code: 'TZS', name: 'Tanzanian Shilling', minorUnits: 2, symbol: 'TSh' },
  { code: 'USD', name: 'US Dollar', minorUnits: 2, symbol: '$' },
  { code: 'KES', name: 'Kenyan Shilling', minorUnits: 2, symbol: 'KSh' },
];

async function main() {
  for (const c of CURRENCIES) {
    await prisma.currency.upsert({ where: { code: c.code }, update: {}, create: c });

    const systemWallets = [
      { code: systemWalletCode.float(c.code), kind: 'SYSTEM_FLOAT' as const, allowNegative: true },
      { code: systemWalletCode.fees(c.code), kind: 'SYSTEM_FEES' as const, allowNegative: false },
      { code: systemWalletCode.fx(c.code), kind: 'SYSTEM_FX' as const, allowNegative: true },
    ];
    if (c.code === 'TZS') {
      systemWallets.push({ code: systemWalletCode.float(c.code, 'RELOADLY_AIRTIME'), kind: 'SYSTEM_FLOAT' as const, allowNegative: true });
      systemWallets.push({ code: systemWalletCode.float(c.code, 'PAYIN'), kind: 'SYSTEM_FLOAT' as const, allowNegative: true });
    }
    for (const w of systemWallets) {
      await prisma.wallet.upsert({
        where: { systemCode: w.code },
        update: {},
        create: { kind: w.kind, systemCode: w.code, currencyCode: c.code, allowNegative: w.allowNegative },
      });
    }
  }

  const hasRate = await prisma.exchangeRate.findFirst({ where: { baseCurrency: 'USD', quoteCurrency: 'TZS' } });
  if (!hasRate) {
    // Placeholder for the prototype; replace with a rate feed (e.g. Bank of Tanzania) later.
    await prisma.exchangeRate.create({ data: { baseCurrency: 'USD', quoteCurrency: 'TZS', rate: '2500', source: 'MANUAL' } });
  }
  const hasKesRate = await prisma.exchangeRate.findFirst({ where: { baseCurrency: 'TZS', quoteCurrency: 'KES' } });
  if (!hasKesRate) {
    await prisma.exchangeRate.create({ data: { baseCurrency: 'TZS', quoteCurrency: 'KES', rate: '0.051', source: 'MANUAL' } });
  }

  // Borderless corridors (blueprint §7): only reviewed routes are ACTIVE; everything else
  // stays SUSPENDED and is shown as unavailable.
  await prisma.paymentCorridor.upsert({
    where: {
      originCountry_destinationCountry_sourceCurrency_destinationCurrency_providerName: {
        originCountry: 'TZ', destinationCountry: 'KE', sourceCurrency: 'TZS', destinationCurrency: 'KES', providerName: 'SIMULATED',
      },
    },
    update: {},
    create: {
      originCountry: 'TZ', destinationCountry: 'KE', sourceCurrency: 'TZS', destinationCurrency: 'KES',
      providerName: 'SIMULATED', allowedTypes: ['SEND'],
      minAmount: 100_000n, maxAmount: 3_000_000_00n, status: 'ACTIVE',
    },
  });

  // Fee schedule as data (see fee.service.ts). Only seeded once, so later changes made in the
  // back office are never overwritten.
  if ((await prisma.feeRule.count()) === 0) {
    await prisma.feeRule.create({
      data: {
        transactionType: 'WITHDRAWAL',
        bps: 50,
        minFee: 50_000n,
        maxFee: 500_000n,
        note: 'Prototype pricing: 0.5%, TZS 500 – 5,000. Max matches the reported BoT wallet-to-bank cap (circular effective 2025-07-01); confirm against the official circular.',
      },
    });
  }

  // MVP V2 sandbox billers. Each biller is paid through a collection-account Business owned
  // by a system user, so bill payments reuse the merchant-payment engine.
  const billerOwner = await prisma.user.upsert({
    where: { phoneNumber: '+255600000001' },
    update: {},
    create: { phoneNumber: '+255600000001', passwordHash: 'system-no-login', status: 'ACTIVE', kycStatus: 'APPROVED', kycTier: 'TIER_2' },
  });
  const BILLERS = [
    { code: 'LUKU', name: 'TANESCO LUKU', category: 'ELECTRICITY', referenceLabel: 'Meter number', referencePattern: '^[0-9]{11}$', merchantCode: 'SPBLUKU01' },
    { code: 'GEPG', name: 'GePG Government Bills', category: 'GOVERNMENT', referenceLabel: 'Control number', referencePattern: '^99[0-9]{10}$', merchantCode: 'SPBGEPG01' },
    { code: 'DSTV', name: 'DStv', category: 'TV', referenceLabel: 'Smartcard number', referencePattern: '^[0-9]{10}$', merchantCode: 'SPBDSTV01' },
    { code: 'DAWASA', name: 'DAWASA Water', category: 'WATER', referenceLabel: 'Account number', referencePattern: '^[0-9]{6,12}$', merchantCode: 'SPBDAWA01' },
    { code: 'SCHOOL_DEMO', name: 'Example Secondary School', category: 'SCHOOL', referenceLabel: 'Control number', referencePattern: '^99[0-9]{10}$', merchantCode: 'SPBSCHL01' },
  ] as const;
  for (const b of BILLERS) {
    const business = await prisma.business.upsert({
      where: { merchantCode: b.merchantCode },
      update: {},
      create: {
        ownerId: billerOwner.id,
        merchantCode: b.merchantCode,
        legalName: `${b.name} (sandbox collection account)`,
        tradingName: b.name,
        category: 'BILLER',
        kycStatus: 'APPROVED',
      },
    });
    await prisma.biller.upsert({
      where: { code: b.code },
      update: { referencePattern: b.referencePattern, referenceLabel: b.referenceLabel },
      create: {
        code: b.code,
        name: b.name,
        category: b.category,
        referenceLabel: b.referenceLabel,
        referencePattern: b.referencePattern,
        businessId: business.id,
      },
    });
  }

  console.log('Seed complete');
}

main()
  .catch((err) => {
    console.error(err);
    process.exit(1);
  })
  .finally(() => prisma.$disconnect());

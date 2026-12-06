import { prisma } from '../lib/prisma';
import { AppError } from '../lib/errors';
import { fromMinorUnits } from '../lib/money';
import { decodeTanqr, TanqrError } from '../lib/tanqr';
import { minorUnitsOf } from './receipt.service';

/**
 * Scan to pay: turns the text of a QR code the customer scanned into what the app should do.
 *
 *   surepesa:pay:+2557XXXXXXXX         a customer's "My QR Code"           -> PERSON
 *   TANQR, SurePesa template, static   a merchant's printed code          -> MERCHANT (customer types the amount)
 *   TANQR with a QrCode token (62/05)  a merchant's one-off amount request -> MERCHANT (amount fixed)
 *   TANQR with a checkout token        a POS / checkout payment request    -> PAYMENT_REQUEST
 *
 * Only reads; nothing is paid here. The CRC is verified before any field is trusted, and the
 * amounts returned come from the database, never from the scanned text.
 */
export type ScannedCode =
  | { kind: 'PERSON'; phone: string }
  | {
      kind: 'MERCHANT';
      merchantCode: string;
      merchantName: string;
      verified: boolean;
      /** Set when the code is a one-off request for an exact amount. */
      amount: string | null;
      qrToken: string | null;
    }
  | {
      kind: 'PAYMENT_REQUEST';
      checkoutToken: string;
      merchantCode: string;
      merchantName: string;
      verified: boolean;
      amount: string;
      description: string | null;
      reference: string;
    };

const PERSON = /^surepesa:pay:(\+255[67]\d{8})$/i;
const LEGACY_LINK = /^surepesa:\/\/pay\?qr=([A-Za-z0-9_-]{8,64})$/i;

const notSurePesa = () =>
  new AppError('QR_NOT_SUPPORTED', 'This is not a SurePesa payment code. Ask for a SurePesa QR or enter the merchant code.', 422);

export async function resolveScannedCode(payload: string, viewerUserId: string): Promise<ScannedCode> {
  const text = payload.trim();

  const person = PERSON.exec(text)?.[1];
  if (person) {
    const viewer = await prisma.user.findUnique({ where: { id: viewerUserId }, select: { phoneNumber: true } });
    if (viewer?.phoneNumber === person) {
      throw new AppError('QR_IS_YOURS', 'This is your own QR code. Scan someone else’s code to pay them.', 422);
    }
    return { kind: 'PERSON', phone: person };
  }

  const legacy = LEGACY_LINK.exec(text)?.[1];
  if (legacy) return merchantFromQrToken(legacy);

  let decoded;
  try {
    decoded = decodeTanqr(text);
  } catch (err) {
    if (err instanceof TanqrError) {
      if (err.code === 'CRC_MISMATCH') {
        throw new AppError('QR_DAMAGED', 'This QR code could not be read correctly. Try scanning it again.', 422);
      }
      throw notSurePesa();
    }
    throw err;
  }
  if (!decoded.merchantCode) {
    throw new AppError('QR_OTHER_PROVIDER', 'This QR code belongs to another payment provider. SurePesa can only pay SurePesa codes for now.', 422);
  }

  const token = decoded.additionalData.referenceLabel;
  if (token) {
    const intent = await prisma.paymentIntent.findUnique({ where: { checkoutToken: token }, include: { business: true } });
    if (intent) {
      if (intent.business.merchantCode !== decoded.merchantCode.toUpperCase()) throw notSurePesa();
      if (intent.status === 'SUCCEEDED') throw new AppError('QR_ALREADY_USED', 'This payment request has already been paid', 422);
      if (intent.status !== 'CREATED' || intent.expiresAt <= new Date()) {
        throw new AppError('QR_EXPIRED', 'This payment request is no longer open. Ask the merchant for a new code.', 422);
      }
      const units = await minorUnitsOf(intent.currencyCode);
      return {
        kind: 'PAYMENT_REQUEST',
        checkoutToken: token,
        merchantCode: intent.business.merchantCode,
        merchantName: intent.business.tradingName,
        verified: intent.business.kycStatus === 'APPROVED',
        amount: fromMinorUnits(intent.amount, units),
        description: intent.description,
        reference: intent.reference,
      };
    }
    const qr = await merchantFromQrToken(token);
    if (qr.merchantCode !== decoded.merchantCode.toUpperCase()) throw notSurePesa();
    return qr;
  }

  const business = await prisma.business.findUnique({ where: { merchantCode: decoded.merchantCode.toUpperCase() } });
  if (!business || !business.isActive) throw new AppError('MERCHANT_NOT_FOUND', 'No merchant uses this code', 404);
  return {
    kind: 'MERCHANT',
    merchantCode: business.merchantCode,
    merchantName: business.tradingName,
    verified: business.kycStatus === 'APPROVED',
    amount: null,
    qrToken: null,
  };
}

async function merchantFromQrToken(token: string): Promise<Extract<ScannedCode, { kind: 'MERCHANT' }>> {
  const qr = await prisma.qrCode.findUnique({ where: { token }, include: { business: true } });
  if (!qr || !qr.isActive || !qr.business.isActive) {
    throw new AppError('QR_INVALID', 'This QR code is no longer valid. Ask the merchant for a new one.', 422);
  }
  if (qr.type === 'DYNAMIC') {
    if (qr.usedAt) throw new AppError('QR_ALREADY_USED', 'This payment request has already been paid', 422);
    if (qr.expiresAt && qr.expiresAt <= new Date()) {
      throw new AppError('QR_EXPIRED', 'This payment request has expired. Ask the merchant for a new code.', 422);
    }
  }
  const units = await minorUnitsOf(qr.currencyCode);
  return {
    kind: 'MERCHANT',
    merchantCode: qr.business.merchantCode,
    merchantName: qr.business.tradingName,
    verified: qr.business.kycStatus === 'APPROVED',
    amount: qr.type === 'DYNAMIC' && qr.amount !== null ? fromMinorUnits(qr.amount, units) : null,
    qrToken: qr.token,
  };
}

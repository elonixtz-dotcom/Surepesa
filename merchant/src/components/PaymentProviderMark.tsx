import { useState } from 'react';
import type { PaymentSource } from '../lib/types';
import mpesaArtwork from '../assets/payment-brands/mpesa.png';
import mixxArtwork from '../assets/payment-brands/mixx.png';
import airtelArtwork from '../assets/payment-brands/airtel.png';
import halopesaArtwork from '../assets/payment-brands/halopesa.png';
import crdbArtwork from '../assets/payment-brands/crdb.png';
import visaArtwork from '../assets/payment-brands/visa.svg';
import mastercardArtwork from '../assets/payment-brands/mastercard.svg';
import unionpayArtwork from '../assets/payment-brands/unionpay.svg';
import './payment-providers.css';

export type PaymentProviderMethod = 'MOBILE_MONEY' | 'CARD' | 'BANK';

export interface PaymentProvider {
  readonly id: string;
  readonly name: string;
  readonly method: PaymentProviderMethod;
  /** Available in the POS simulator; this is not live provider activation. */
  readonly testAvailable: boolean;
}

/** Presentation metadata only. Payment amounts and counts come from the API. */
export const providerCatalog = [
  { id: 'mpesa', name: 'M-Pesa', method: 'MOBILE_MONEY', testAvailable: true },
  { id: 'mixx', name: 'Mixx by Yas', method: 'MOBILE_MONEY', testAvailable: true },
  { id: 'airtel', name: 'Airtel Money', method: 'MOBILE_MONEY', testAvailable: true },
  { id: 'halopesa', name: 'HaloPesa', method: 'MOBILE_MONEY', testAvailable: true },
  { id: 'visa', name: 'Visa', method: 'CARD', testAvailable: true },
  { id: 'mastercard', name: 'Mastercard', method: 'CARD', testAvailable: true },
  { id: 'unionpay', name: 'UnionPay', method: 'CARD', testAvailable: true },
  { id: 'crdb', name: 'CRDB Bank', method: 'BANK', testAvailable: true },
  { id: 'other-bank', name: 'Other bank', method: 'BANK', testAvailable: true },
  { id: 'nbc', name: 'NBC', method: 'BANK', testAvailable: false },
  { id: 'nmb', name: 'NMB', method: 'BANK', testAvailable: false },
] as const satisfies readonly PaymentProvider[];

type ProviderId = (typeof providerCatalog)[number]['id'];

const artwork: Partial<Record<ProviderId, string>> = {
  mpesa: mpesaArtwork,
  mixx: mixxArtwork,
  airtel: airtelArtwork,
  halopesa: halopesaArtwork,
  crdb: crdbArtwork,
  visa: visaArtwork,
  mastercard: mastercardArtwork,
  unionpay: unionpayArtwork,
};

const aliases: Readonly<Record<string, ProviderId>> = {
  mpesa: 'mpesa',
  mpesatz: 'mpesa',
  vodacommpesa: 'mpesa',
  mixx: 'mixx',
  mixxbyyas: 'mixx',
  yastz: 'mixx',
  airtel: 'airtel',
  airteltz: 'airtel',
  airtelmoney: 'airtel',
  halo: 'halopesa',
  halopesa: 'halopesa',
  visa: 'visa',
  mastercard: 'mastercard',
  unionpay: 'unionpay',
  chinaunionpay: 'unionpay',
  crdb: 'crdb',
  crdbbank: 'crdb',
  otherbank: 'other-bank',
  nbc: 'nbc',
  nbcbank: 'nbc',
  nmb: 'nmb',
  nmbbank: 'nmb',
};

function normalized(value: string) {
  return value.toLowerCase().replace(/[^a-z0-9]/g, '');
}

/** Match API brand codes or display names without guessing a funding provider. */
export function resolvePaymentProvider(provider?: string | null) {
  const id = aliases[normalized(provider?.trim() ?? '')];
  return providerCatalog.find(item => item.id === id);
}

function methodKind(method?: string): PaymentProviderMethod | undefined {
  switch (normalized(method ?? '')) {
    case 'mobilemoney': return 'MOBILE_MONEY';
    case 'card': return 'CARD';
    case 'bank':
    case 'banktransfer': return 'BANK';
    default: return undefined;
  }
}

function MethodIcon({ method }: { method?: PaymentProviderMethod }) {
  return (
    <svg viewBox="0 0 24 24" fill="none" stroke="currentColor" strokeWidth="1.6" strokeLinecap="round" strokeLinejoin="round" aria-hidden="true" focusable="false">
      {method === 'BANK' ? <>
        <path d="m3 9 9-5 9 5H3ZM3 20h18M5 18v-6m5 6v-6m4 6v-6m5 6v-6" />
      </> : method === 'CARD' ? <>
        <rect x="3" y="5" width="18" height="14" rx="3" />
        <path d="M3 10h18M7 15h4" />
      </> : method === 'MOBILE_MONEY' ? <>
        <rect x="6.5" y="2.5" width="11" height="19" rx="2.5" />
        <path d="M10 6h4m-3 12h2" />
      </> : <>
        <rect x="3" y="5" width="18" height="14" rx="3" />
        <path d="M17 10h4v4h-4a2 2 0 0 1 0-4Z" />
      </>}
    </svg>
  );
}

export interface PaymentProviderMarkProps {
  provider?: string | null;
  method?: string;
  className?: string;
}

/**
 * Bundled artwork with an accessible name and a readable fallback.
 * This mark does not imply activation, acceptance or a recorded payment.
 * Parents own availability and test-status labels for their particular context.
 */
export function PaymentProviderMark({ provider, method, className = '' }: PaymentProviderMarkProps) {
  const suppliedName = provider?.trim() ?? '';
  const entry = resolvePaymentProvider(suppliedName);
  const name = entry?.name ?? (suppliedName || 'Not recorded');
  const source = entry ? artwork[entry.id] : undefined;
  const [failedSource, setFailedSource] = useState<string | undefined>();
  const showArtwork = source != null && failedSource !== source;
  const kind = entry?.method ?? methodKind(method);

  return (
    <span
      className={`payment-provider-mark${showArtwork ? ' payment-provider-mark--artwork' : ' payment-provider-mark--fallback'}${suppliedName ? '' : ' payment-provider-mark--unrecorded'}${className ? ` ${className}` : ''}`}
      role="img"
      aria-label={name}
      title={name}
      data-provider={entry?.id ?? 'unknown'}
      data-method={kind}
    >
      {showArtwork ? (
        <img src={source} alt="" aria-hidden="true" decoding="async" draggable={false} onError={() => setFailedSource(source)} />
      ) : (
        <span className="payment-provider-mark__fallback" aria-hidden="true">
          <MethodIcon method={kind} />
          <span className="payment-provider-mark__name">{name}</span>
        </span>
      )}
    </span>
  );
}

/** Grouped reports can omit entry/channel fields without inventing their value. */
export type PaymentSourceBadgeValue = Pick<PaymentSource, 'method' | 'brandName' | 'execution'>
  & Partial<Omit<PaymentSource, 'method' | 'brandName' | 'execution'>>;

export interface PaymentSourceBadgeProps {
  source?: PaymentSourceBadgeValue | null;
  className?: string;
}

const methodNames: Record<PaymentSource['method'], string> = {
  MOBILE_MONEY: 'Mobile money',
  CARD: 'Card',
  BANK: 'Bank transfer',
  WALLET: 'SurePesa wallet',
  UNKNOWN: 'Not recorded',
};

/** Funding source, entry method and test execution are separate factual labels. */
export function PaymentSourceBadge({ source, className = '' }: PaymentSourceBadgeProps) {
  const suppliedBrand = source?.brandName?.trim() || source?.brandCode?.trim() || null;
  const knownBrand = resolvePaymentProvider(suppliedBrand);
  const methodName = source ? methodNames[source.method] : 'Not recorded';
  const providerName = source?.brandName?.trim() || knownBrand?.name;
  const name = providerName || methodName;
  const markName = providerName || (source?.method === 'WALLET' ? 'SurePesa wallet' : undefined);
  const entryName = source?.entryMethod === 'QR' ? 'QR entry'
    : source?.entryMethod === 'PUSH_BILL' ? 'PushBill entry' : null;
  const missingBrand = !providerName && source?.method === 'BANK' ? 'Bank not recorded'
    : !providerName && (source?.method === 'MOBILE_MONEY' || source?.method === 'CARD') ? 'Network not recorded' : null;
  const showMethod = source != null && source.method !== 'UNKNOWN' && name !== methodName;
  const isTest = source?.execution === 'SIMULATED';

  return (
    <span className={`payment-source-badge${className ? ` ${className}` : ''}`}>
      <span className="payment-source-badge__artwork" aria-hidden="true">
        <PaymentProviderMark provider={markName} method={source?.method} />
      </span>
      <span className="payment-source-badge__labels">
        <span className="payment-source-badge__name">{name}</span>
        {(showMethod || missingBrand || entryName || isTest) && (
          <span className="payment-source-badge__details">
            {showMethod && <span>{methodName}</span>}
            {missingBrand && <span>{missingBrand}</span>}
            {entryName && <span>{entryName}</span>}
            {isTest && <span className="payment-source-badge__test">Test</span>}
          </span>
        )}
      </span>
    </span>
  );
}

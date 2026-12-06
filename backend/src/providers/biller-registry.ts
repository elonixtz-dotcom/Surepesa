import { env } from '../config/env';
import { AppError } from '../lib/errors';
import { BillerAdapter, BillPaymentAdapter } from './biller-adapter';
import { simulatedBiller } from './simulated-biller';

const billerAdapters = new Map<string, BillerAdapter>();
const billPaymentAdapters = new Map<string, BillPaymentAdapter>();

if (env.NODE_ENV !== 'production') billerAdapters.set(simulatedBiller.name, simulatedBiller);

/** Called by a provider-specific adapter module during server startup. */
export function registerBillerAdapter(adapter: BillerAdapter): void {
  billerAdapters.set(adapter.name, adapter);
}

/** Called by a licensed-provider settlement adapter module during server startup. */
export function registerBillPaymentAdapter(adapter: BillPaymentAdapter): void {
  billPaymentAdapters.set(adapter.name, adapter);
}

export function getBillerAdapter(): BillerAdapter {
  const name = env.BILLER_PROVIDER;
  const adapter = billerAdapters.get(name);
  if (!adapter) throw new AppError('BILLER_PROVIDER_UNAVAILABLE', `Biller provider ${name} is not configured`, 503);
  if (env.NODE_ENV === 'production' && adapter.name === simulatedBiller.name) {
    throw new AppError('BILLER_PROVIDER_UNAVAILABLE', 'Simulated bill inquiry is disabled in production', 503);
  }
  return adapter;
}

export function getBillPaymentAdapter(): BillPaymentAdapter {
  const name = env.BILL_PAYMENT_PROVIDER;
  const adapter = billPaymentAdapters.get(name);
  if (!adapter) throw new AppError('BILL_PAYMENT_PROVIDER_UNAVAILABLE', `Bill payment provider ${name} is not configured`, 503);
  return adapter;
}

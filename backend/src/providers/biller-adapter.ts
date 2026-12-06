import { ProviderCallback, ProviderResult } from './payment-provider';

export interface BillInquiryResult {
  status: 'VERIFIED' | 'REJECTED' | 'EXPIRED';
  beneficiaryName?: string;
  description?: string;
  amountType?: 'FIXED' | 'VARIABLE';
  amount?: bigint;
  minAmount?: bigint;
  maxAmount?: bigint;
  validUntil?: Date;
  providerRef?: string;
  failureReason?: string;
}

export interface BillerAdapter {
  readonly name: string;
  inquire(billerCode: string, reference: string): Promise<BillInquiryResult>;
  resolveControlNumber?(reference: string): Promise<{ billerCode: string } | null>;
}

/** Provider-specific bill settlement contract. Implement only from the licensed provider's UAT specification. */
export interface BillPaymentAdapter {
  readonly name: string;
  pay(input: {
    reference: string;
    providerReference?: string;
    amount: bigint;
    currency: string;
    idempotencyKey: string;
  }): Promise<ProviderResult>;
  queryPayment(input: {
    reference: string;
    providerReference?: string;
  }): Promise<ProviderResult>;
  parseCallback(rawBody: Buffer, headers: Record<string, string | string[] | undefined>): ProviderCallback;
}

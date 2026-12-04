import { createHash } from 'node:crypto';

/**
 * Boundary for bill inquiry (brief §3 "Automatic bill inquiry"). Real adapters (GePG,
 * TANESCO LUKU, DStv, water utilities) implement this; the engine never calls them directly.
 */
export interface BillInquiryResult {
  status: 'VERIFIED' | 'REJECTED' | 'EXPIRED';
  beneficiaryName?: string;
  description?: string;
  amountType?: 'FIXED' | 'VARIABLE';
  amount?: bigint; // minor units
  minAmount?: bigint;
  maxAmount?: bigint;
  validUntil?: Date;
  providerRef?: string;
  failureReason?: string;
}

export interface BillerAdapter {
  readonly name: string;
  inquire(billerCode: string, reference: string): Promise<BillInquiryResult>;
}

const TZS = (major: number) => BigInt(major) * 100n;

/** Deterministic number in [0, n) from a reference, so the same bill always looks the same. */
function bucket(seed: string, n: number): number {
  return createHash('sha256').update(seed).digest().readUInt32BE(0) % n;
}

/**
 * Sandbox biller. Behaviour is chosen by the reference's last three digits:
 *
 * | Ends in | Result                                        |
 * | ------- | --------------------------------------------- |
 * | 000     | REJECTED (unknown / invalid reference)        |
 * | 999     | EXPIRED (the bill is no longer payable)       |
 * | 777     | VERIFIED, but the amount changes on every re-inquiry (stale-bill tests) |
 * | other   | VERIFIED with a stable, reference-derived amount |
 *
 * LUKU (prepaid electricity) is VARIABLE: the payer chooses TZS 1,000 – 1,000,000.
 */
export class SimulatedBiller implements BillerAdapter {
  readonly name = 'SIMULATED_BILLER';
  private changing = 0;

  async inquire(billerCode: string, reference: string): Promise<BillInquiryResult> {
    if (reference.endsWith('000')) {
      return { status: 'REJECTED', failureReason: 'The biller does not recognise this reference' };
    }
    if (reference.endsWith('999')) {
      return { status: 'EXPIRED', failureReason: 'This bill has expired. Ask the institution for a new one.' };
    }
    const providerRef = `SIMB-${createHash('sha256').update(`${billerCode}:${reference}`).digest('hex').slice(0, 12).toUpperCase()}`;
    const names = ['Juma Hassan', 'Neema Mushi', 'Example Secondary School', 'Mlimani Water Users', 'Amani Kweka'];
    const beneficiaryName = names[bucket(reference, names.length)]!;

    if (billerCode === 'LUKU') {
      return {
        status: 'VERIFIED',
        beneficiaryName,
        description: `TANESCO prepaid meter ${reference}`,
        amountType: 'VARIABLE',
        minAmount: TZS(1_000),
        maxAmount: TZS(1_000_000),
        validUntil: new Date(Date.now() + 24 * 3600_000),
        providerRef,
      };
    }

    let major = 5_000 + bucket(`${billerCode}:${reference}`, 400) * 1_000; // 5,000 – 404,000
    if (reference.endsWith('777')) major += 1_000 * (++this.changing);
    const descriptions: Record<string, string> = {
      GEPG: 'Government bill',
      DSTV: 'DStv subscription renewal',
      DAWASA: 'Water bill',
      SCHOOL_DEMO: 'School fees',
    };
    return {
      status: 'VERIFIED',
      beneficiaryName,
      description: descriptions[billerCode] ?? 'Bill payment',
      amountType: 'FIXED',
      amount: TZS(major),
      validUntil: new Date(Date.now() + 7 * 24 * 3600_000),
      providerRef,
    };
  }
}

export const simulatedBiller = new SimulatedBiller();

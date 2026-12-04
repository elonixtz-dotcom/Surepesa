import { createHash } from 'node:crypto';

/**
 * Boundary for the national identity registry (NIDA). A live adapter needs an approved
 * NIDA / licensed-aggregator agreement (architecture §Provider boundary); until then this
 * simulator stands in. The KYC engine only ever talks to `NidaAdapter`.
 */
export interface NidaQuery {
  nin: string; // 20 digits, no separators
}

export interface NidaRecord {
  firstName: string;
  middleName?: string;
  lastName: string;
  dateOfBirth: string; // YYYY-MM-DD
  sex: 'M' | 'F';
  /** Opaque handle to the registry photo, used for face matching. Never shown to the customer. */
  photoRef: string;
}

export type NidaLookupResult =
  | { status: 'FOUND'; record: NidaRecord; providerRef: string }
  | { status: 'NOT_FOUND'; providerRef: string }
  | { status: 'UNAVAILABLE'; reason: string };

export interface NidaAdapter {
  readonly name: string;
  lookup(query: NidaQuery, declared: { firstName: string; middleName?: string; lastName: string }): Promise<NidaLookupResult>;
}

/**
 * Sandbox NIDA registry. Behaviour is chosen by the NIN's last two digits:
 *
 * | Ends in | Result                                                         |
 * | ------- | -------------------------------------------------------------- |
 * | 00      | NOT_FOUND                                                      |
 * | 99      | UNAVAILABLE (registry timeout: the case goes to a person)      |
 * | 11      | FOUND, but registered to a different person (name mismatch)    |
 * | 22      | FOUND, middle name differs from what was declared (review)     |
 * | 33      | FOUND; the simulated face match will FAIL                      |
 * | 44      | FOUND; the simulated face match is inconclusive (review)       |
 * | other   | FOUND with the declared names                                  |
 *
 * The date of birth always comes from the NIN's first eight digits (YYYYMMDD), as on a real NIN.
 */
export class SimulatedNida implements NidaAdapter {
  readonly name = 'SIMULATED_NIDA';

  async lookup(query: NidaQuery, declared: { firstName: string; middleName?: string; lastName: string }): Promise<NidaLookupResult> {
    const providerRef = `NIDA-SIM-${createHash('sha256').update(query.nin).digest('hex').slice(0, 10).toUpperCase()}`;
    const tail = query.nin.slice(-2);
    if (tail === '00') return { status: 'NOT_FOUND', providerRef };
    if (tail === '99') return { status: 'UNAVAILABLE', reason: 'NIDA registry did not answer in time' };

    const d = query.nin.slice(0, 8);
    const dateOfBirth = `${d.slice(0, 4)}-${d.slice(4, 6)}-${d.slice(6, 8)}`;
    const sex = createHash('sha256').update(`sex:${query.nin}`).digest()[0]! % 2 === 0 ? 'M' : 'F';
    const photoRef = `nida-photo:${createHash('sha256').update(`photo:${query.nin}`).digest('hex').slice(0, 16)}:${tail}`;

    if (tail === '11') {
      return { status: 'FOUND', providerRef, record: { firstName: 'Rehema', middleName: 'Juma', lastName: 'Mrisho', dateOfBirth, sex, photoRef } };
    }
    const middleName = tail === '22' ? 'Halima' : declared.middleName;
    return { status: 'FOUND', providerRef, record: { firstName: declared.firstName, middleName, lastName: declared.lastName, dateOfBirth, sex, photoRef } };
  }
}

export const simulatedNida = new SimulatedNida();

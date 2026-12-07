interface PreferenceStorage {
  getItem(key: string): string | null;
  setItem(key: string, value: string): void;
}

const preferenceKey = (businessId: string) => `surepesa:merchant:first-payment-skipped:v1:${encodeURIComponent(businessId)}`;

/** Payment milestones and unavailable payout setup never block business setup. */
export function requiredSetupSteps<T extends { key: string; done: boolean }>(steps: readonly T[]): T[] {
  return steps.filter(step => step.key === 'details' || step.key === 'verification');
}

export function firstPaymentSuggestionSkipped(businessId: string, storage?: PreferenceStorage): boolean {
  if (!businessId) return false;
  try {
    return (storage ?? window.localStorage).getItem(preferenceKey(businessId)) === '1';
  } catch {
    return false;
  }
}

/** A display preference only; it never changes payment or onboarding records. */
export function skipFirstPaymentSuggestion(businessId: string, storage?: PreferenceStorage): boolean {
  if (!businessId) return false;
  try {
    (storage ?? window.localStorage).setItem(preferenceKey(businessId), '1');
    return true;
  } catch {
    return false;
  }
}

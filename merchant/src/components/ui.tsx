import { ReactNode, useCallback, useEffect, useState } from 'react';

/** "42500.00" -> "TZS 42,500" (keeps cents only when there are some). */
export function tzs(amount: string | null | undefined, currency = 'TZS'): string {
  if (amount == null) return 'Any amount';
  const n = Number(amount);
  return `${currency} ${Number.isFinite(n) ? n.toLocaleString('en-US', { maximumFractionDigits: 2 }) : amount}`;
}

export const when = (iso: string | null | undefined) =>
  iso ? new Date(iso).toLocaleString('en-GB', { day: 'numeric', month: 'short', hour: '2-digit', minute: '2-digit' }) : '—';

const errorText = (e: unknown) => (e instanceof Error ? e.message : 'Something went wrong');

/** Loads data for a section and exposes reload; a 401 signs the merchant out. */
export function useLoad<T>(load: () => Promise<T>, onSignedOut?: () => void) {
  const [data, setData] = useState<T | null>(null);
  const [error, setError] = useState<string | null>(null);
  const reload = useCallback(() => {
    load()
      .then((d) => {
        setData(d);
        setError(null);
      })
      .catch((e) => ((e as { status?: number })?.status === 401 && onSignedOut ? onSignedOut() : setError(errorText(e))));
  }, [load, onSignedOut]);
  useEffect(reload, [reload]);
  return { data, error, reload };
}

/** Runs an action with busy/error state, for buttons and forms. */
export function useAction() {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const run = useCallback(async <T,>(fn: () => Promise<T>): Promise<T | undefined> => {
    setBusy(true);
    setError(null);
    try {
      return await fn();
    } catch (e) {
      setError(errorText(e));
      return undefined;
    } finally {
      setBusy(false);
    }
  }, []);
  return { busy, error, setError, run };
}

export function SectionHead({ title, sub, action }: { title: string; sub?: string; action?: ReactNode }) {
  return (
    <div className="section-head enter">
      <div>
        <h1>{title}</h1>
        {sub && <p>{sub}</p>}
      </div>
      <div className="spacer" />
      {action}
    </div>
  );
}

const TONES: Record<string, 'good' | 'warn' | 'bad' | ''> = {
  SUCCEEDED: 'good', ACTIVE: 'good', DELIVERED: 'good', PENDING: 'warn', CREATED: '', RETRYING: 'warn', SUSPENDED: 'warn',
  FAILED: 'bad', DEAD: 'bad', EXPIRED: '', CANCELLED: '', RETIRED: '', REVOKED: 'bad', INACTIVE: '',
};

export function Status({ value, label }: { value: string; label?: string }) {
  const tone = TONES[value] ?? '';
  return <span className={`pill ${tone}`}>{label ?? value.charAt(0) + value.slice(1).toLowerCase().replace(/_/g, ' ')}</span>;
}

export function CopyButton({ text, label = 'Copy' }: { text: string; label?: string }) {
  const [copied, setCopied] = useState(false);
  return (
    <button
      type="button"
      className="btn ghost sm"
      onClick={async () => {
        await navigator.clipboard.writeText(text).catch(() => undefined);
        setCopied(true);
        setTimeout(() => setCopied(false), 1500);
      }}
    >
      {copied ? 'Copied' : label}
    </button>
  );
}

/** Centred dialog using the portal's backdrop/dialog styles. Escape and backdrop click close it. */
export function Modal({ open, title, onClose, children }: { open: boolean; title: string; onClose: () => void; children: ReactNode }) {
  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => e.key === 'Escape' && onClose();
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [open, onClose]);
  return (
    <div className="backdrop" data-state={open ? 'open' : 'closed'} onMouseDown={(e) => e.target === e.currentTarget && onClose()} aria-hidden={!open}>
      <div className="dialog" role="dialog" aria-modal="true" aria-label={title}>
        <h2>{title}</h2>
        {open && children}
      </div>
    </div>
  );
}

/** A secret shown exactly once (API key, webhook signing secret). */
export function OneTimeSecret({ label, value }: { label: string; value: string }) {
  return (
    <div className="secret-once">
      <p>
        <b>{label}</b> Copy it now: for your security we will not show it again.
      </p>
      <div className="payload mono">{value}</div>
      <CopyButton text={value} label="Copy secret" />
    </div>
  );
}

export function Empty({ title, children }: { title: string; children?: ReactNode }) {
  return (
    <div className="empty">
      <h3>{title}</h3>
      {children && <p>{children}</p>}
    </div>
  );
}

export function Failed({ error, onRetry }: { error: string; onRetry: () => void }) {
  return (
    <div className="card empty enter">
      <h3>We couldn't load this</h3>
      <p>{error}</p>
      <button className="btn" onClick={onRetry}>Try again</button>
    </div>
  );
}

export function Loading() {
  return (
    <div className="card enter">
      <div className="skeleton" style={{ height: 18, width: '40%' }} />
      <div className="skeleton" style={{ height: 14, width: '80%', marginTop: 14 }} />
      <div className="skeleton" style={{ height: 14, width: '65%', marginTop: 10 }} />
    </div>
  );
}

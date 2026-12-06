import { useState } from 'react';
import { api } from '../lib/api';
import { useAuth } from '../lib/auth';
import { ReasonModal, toast } from './ui';

/**
 * Suspend / reactivate buttons. Suspending is immediate; reactivating files a request that a
 * second officer must approve (maker-checker), so the button says "Request reactivation".
 */
export function AccountStatusActions({ customer, onChanged }: { customer: { id: string; name: string; status: string }; onChanged: () => void }) {
  const { can } = useAuth();
  const [change, setChange] = useState<'SUSPENDED' | 'ACTIVE' | null>(null);
  if (!can('customers:status')) return null;
  return (
    <>
      {customer.status === 'SUSPENDED'
        ? <button className="btn" onClick={() => setChange('ACTIVE')}>Request reactivation</button>
        : customer.status !== 'CLOSED' && <button className="btn danger" onClick={() => setChange('SUSPENDED')}>Suspend account</button>}
      {change && (
        <ReasonModal
          title={change === 'SUSPENDED' ? `Suspend ${customer.name}?` : `Request reactivation of ${customer.name}?`}
          description={change === 'SUSPENDED'
            ? 'Takes effect now. The customer cannot send, pay, withdraw or use their card, and the app tells them their account is suspended.'
            : 'A second officer must approve this request before the account works again. You cannot approve your own request.'}
          label="Reason (recorded in the audit log)"
          confirmLabel={change === 'SUSPENDED' ? 'Suspend now' : 'Send for approval'}
          danger={change === 'SUSPENDED'}
          onConfirm={async (reason) => {
            await api(`/customers/${customer.id}/status`, { method: 'POST', body: { status: change, reason } });
            toast(change === 'SUSPENDED' ? 'Account suspended.' : 'Reactivation requested. A second officer must approve it.');
            onChanged();
          }}
          onClose={() => setChange(null)}
        />
      )}
    </>
  );
}

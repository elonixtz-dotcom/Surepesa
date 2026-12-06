import { useState } from 'react';
import { Link } from 'react-router-dom';
import { api, Page } from '../lib/api';
import { ago, when } from '../lib/format';
import { Badge, Empty, ErrorBox, Loading, PageHead, ReasonModal, toast, useApi } from '../components/ui';

interface Reactivation {
  id: string;
  status: string;
  reason: string;
  customer: { id: string; name: string; phoneNumber: string | null; status: string; suspendedAt: string | null } | null;
  requestedBy: { id: string; fullName: string };
  decidedBy: { id: string; fullName: string } | null;
  decisionNote: string | null;
  createdAt: string;
  decidedAt: string | null;
  mine: boolean;
}

/** Maker-checker: lifting a suspension needs a second Compliance officer or the System Controller. */
export function ReactivationsPage() {
  const [status, setStatus] = useState('PENDING');
  const { data, error, loading, reload } = useApi(() => api<Page<Reactivation>>(`/reactivations?status=${status}`), [status]);
  const [deciding, setDeciding] = useState<{ item: Reactivation; decision: 'approve' | 'reject' } | null>(null);

  return (
    <>
      <PageHead
        title="Reactivations"
        subtitle="Requests to lift a suspension. You cannot decide a request you raised."
        actions={
          <div className="seg" role="group" aria-label="Status">
            {['PENDING', 'APPROVED', 'REJECTED'].map((s) => <button key={s} aria-pressed={status === s} onClick={() => setStatus(s)}>{s === 'PENDING' ? 'Waiting' : s === 'APPROVED' ? 'Approved' : 'Declined'}</button>)}
          </div>
        }
      />
      <div className="card">
        {error != null && <div className="card-pad"><ErrorBox error={error} /></div>}
        {loading && !data ? <Loading /> : data && data.items.length === 0 ? <Empty>No requests here.</Empty> : data && (
          <div className="table-wrap">
            <table>
              <thead><tr><th>Customer</th><th>Suspended</th><th>Reason for reactivating</th><th>Requested by</th><th>{status === 'PENDING' ? '' : 'Decision'}</th></tr></thead>
              <tbody>
                {data.items.map((a) => (
                  <tr key={a.id}>
                    <td>{a.customer ? <span className="party"><Link to={`/customers/${a.customer.id}`}>{a.customer.name}</Link><small>{a.customer.phoneNumber}</small></span> : '—'}</td>
                    <td className="muted">{a.customer?.suspendedAt ? when(a.customer.suspendedAt) : <Badge value={a.customer?.status ?? 'UNKNOWN'} />}</td>
                    <td style={{ maxWidth: 320 }}>{a.reason}</td>
                    <td>{a.requestedBy.fullName}<div className="muted" style={{ fontSize: 12 }}>{ago(a.createdAt)}</div></td>
                    <td>
                      {a.status === 'PENDING' ? (
                        <span style={{ display: 'flex', gap: 6, justifyContent: 'flex-end' }}>
                          <button className="btn sm" onClick={() => setDeciding({ item: a, decision: 'reject' })} disabled={a.mine}>Decline</button>
                          <button className="btn sm primary" onClick={() => setDeciding({ item: a, decision: 'approve' })} disabled={a.mine} title={a.mine ? 'Another officer must decide your request' : undefined}>Approve</button>
                        </span>
                      ) : (
                        <span><Badge value={a.status} /> {a.decidedBy?.fullName}<div className="muted" style={{ fontSize: 12 }}>{a.decisionNote}</div></span>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
      {deciding && (
        <ReasonModal
          title={deciding.decision === 'approve' ? `Reactivate ${deciding.item.customer?.name}?` : 'Decline this reactivation?'}
          description={deciding.decision === 'approve' ? 'The customer can move money again as soon as you confirm.' : 'The account stays suspended.'}
          label="Your note (recorded in the audit log)"
          confirmLabel={deciding.decision === 'approve' ? 'Reactivate' : 'Decline'}
          danger={deciding.decision === 'reject'}
          onConfirm={async (note) => {
            await api(`/reactivations/${deciding.item.id}/${deciding.decision}`, { method: 'POST', body: { note } });
            toast(deciding.decision === 'approve' ? 'Account reactivated.' : 'Request declined.');
            reload();
          }}
          onClose={() => setDeciding(null)}
        />
      )}
    </>
  );
}

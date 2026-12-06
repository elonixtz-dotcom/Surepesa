import { useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { useAuth } from '../lib/auth';
import { api, CaseSummary, Page } from '../lib/api';
import { Empty, ErrorBox, Loading, PageHead, Pager, useApi } from '../components/ui';
import { CaseTable } from './SupportDeskPage';

const VIEWS = [
  { key: 'open', label: 'All open', query: 'open=1' },
  { key: 'mine', label: 'Assigned to me', query: 'mine=1&open=1' },
  { key: 'ESCALATED', label: 'Escalated', query: 'status=ESCALATED' },
  { key: 'RESOLVED', label: 'Resolved', query: 'status=RESOLVED' },
  { key: 'all', label: 'Everything', query: '' },
];

export function CasesPage() {
  const [view, setView] = useState('open');
  const [page, setPage] = useState(1);
  const query = VIEWS.find((v) => v.key === view)!.query;
  const { data, error, loading } = useApi(() => api<Page<CaseSummary>>(`/cases?page=${page}&${query}`), [view, page]);

  return (
    <>
      <PageHead
        title="Cases"
        subtitle="Customer complaints and queries, most urgent first."
        actions={
          <div className="toolbar" role="tablist">
            {VIEWS.map((v) => (
              <button key={v.key} role="tab" aria-selected={view === v.key} className={`btn sm${view === v.key ? ' primary' : ''}`} onClick={() => { setView(v.key); setPage(1); }}>
                {v.label}
              </button>
            ))}
          </div>
        }
      />
      <PushBillReconciliationQueue />
      <CircleFinancialExceptions />
      <SettlementEscalationQueue />
      <div className="card">
        {error != null && <div className="card-pad"><ErrorBox error={error} /></div>}
        {loading && !data ? <Loading /> : data && data.items.length === 0 ? <Empty>No cases in this view.</Empty> : data && (
          <>
            <CaseTable items={data.items} showAssignee />
            <Pager page={data.page} pageSize={data.pageSize} total={data.total} onPage={setPage} />
          </>
        )}
      </div>
    </>
  );
}

interface SettlementEscalation {
  id: string;
  agreementId: string;
  requestedById: string;
  reason: string;
  createdAt: string;
  agreement: { status: string; goal: { title: string; circleId: string } };
  supportCase: { caseId: string; reference: string } | null;
}

function SettlementEscalationQueue() {
  const { can } = useAuth();
  const navigate = useNavigate();
  const [page, setPage] = useState(1);
  const [revision, setRevision] = useState(0);
  const [busy, setBusy] = useState<string | null>(null);
  const [failure, setFailure] = useState<unknown>(null);
  const { data, loading, error } = useApi(
    () => api<Page<SettlementEscalation>>('/circle-settlement-escalations?page=' + page), [page, revision],
  );
  async function openCase(entry: SettlementEscalation) {
    if (busy || !can('cases:manage')) return;
    setBusy(entry.id);
    setFailure(null);
    try {
      const result = await api<CaseSummary>('/circle-settlement-escalations/' + encodeURIComponent(entry.id) + '/case', { method: 'POST' });
      navigate('/cases/' + result.id);
    } catch (e) {
      setFailure(e);
      setRevision(v => v + 1);
    } finally {
      setBusy(null);
    }
  }
  return (
    <div className="card" style={{ marginBottom: 16 }}>
      <div className="card-head">
        <h2>Circle settlement reconciliation requests</h2>
        <button className="btn sm" disabled={loading || busy !== null} onClick={() => setRevision(v => v + 1)}>Refresh</button>
      </div>
      <div className="card-pad">
        <p>Member reports awaiting review or linked to a support case. Opening a case does not authorize a payment or change reserved funds.</p>
        {error != null && <ErrorBox error={error} />}
        {failure != null && <ErrorBox error={failure} />}
      </div>
      {loading ? <Loading /> : !error && data && (data.items.length === 0 ? <Empty>No reconciliation requests.</Empty> : <>
        <div className="table-wrap"><table>
          <thead><tr><th>Request reference</th><th>Goal / settlement</th><th>Member report</th><th>Submitted</th><th>Support case</th></tr></thead>
          <tbody>{data.items.map(entry => <tr key={entry.id}>
            <td className="mono">{entry.id}<div className="muted">{entry.requestedById}</div></td>
            <td>{entry.agreement.goal.title}<div>{entry.agreement.status}</div><div className="mono muted">{entry.agreementId}</div></td>
            <td style={{ whiteSpace: 'pre-wrap', overflowWrap: 'anywhere', minWidth: 180 }}>{entry.reason}</td>
            <td>{new Date(entry.createdAt).toLocaleString()}</td>
            <td>{entry.supportCase ? <Link to={'/cases/' + entry.supportCase.caseId}>{entry.supportCase.reference}</Link>
              : can('cases:manage') ? <button className="btn sm primary" disabled={busy !== null} onClick={() => void openCase(entry)}>{busy === entry.id ? 'Opening…' : 'Open support case'}</button>
              : 'Awaiting authorized officer'}</td>
          </tr>)}</tbody>
        </table></div>
        <Pager page={data.page} pageSize={data.pageSize} total={data.total} onPage={setPage} />
      </>)}
    </div>
  );
}

interface PushBillException {
  id: string;
  reference: string;
  state: string;
  mode: string;
  amount: string;
  currencyCode: string;
  updatedAt: string;
  paymentTransaction: { id: string; reference: string; status: string } | null;
  supportCase: { caseId: string; reference: string } | null;
}

/** Only unresolved financial exceptions, not private request notes or recipient details. */
function PushBillReconciliationQueue() {
  const { can } = useAuth();
  const navigate = useNavigate();
  const [page, setPage] = useState(1);
  const [revision, setRevision] = useState(0);
  const [busy, setBusy] = useState<string | null>(null);
  const [failure, setFailure] = useState<unknown>(null);
  const { data, loading, error } = useApi(
    () => api<Page<PushBillException>>('/pushbill-reconciliation?page=' + page), [page, revision],
  );
  async function openCase(entry: PushBillException) {
    if (busy || !can('cases:manage')) return;
    setBusy(entry.id);
    setFailure(null);
    try {
      const result = await api<CaseSummary>('/pushbill-reconciliation/' + encodeURIComponent(entry.id) + '/case', { method: 'POST' });
      navigate('/cases/' + result.id);
    } catch (e) {
      setFailure(e);
      setRevision(v => v + 1);
    } finally {
      setBusy(null);
    }
  }
  return (
    <div className="card" style={{ marginBottom: 16 }}>
      <div className="card-head">
        <h2>PushBill payment reconciliation</h2>
        <button className="btn sm" disabled={loading || busy !== null} onClick={() => setRevision(v => v + 1)}>Refresh</button>
      </div>
      <div className="card-pad">
        <p>Unresolved payment outcomes only. Investigate using transaction evidence; opening a case never retries or authorizes a payment.</p>
        {error != null && <ErrorBox error={error} />}
        {failure != null && <ErrorBox error={failure} />}
      </div>
      {loading ? <Loading /> : !error && data && (data.items.length === 0 ? <Empty>No PushBill payment exceptions.</Empty> : <>
        <div className="table-wrap"><table>
          <thead><tr><th>PushBill reference</th><th>Mode / status</th><th>Amount (minor units)</th><th>Transaction</th><th>Updated</th><th>Support case</th></tr></thead>
          <tbody>{data.items.map(entry => <tr key={entry.id}>
            <td className="mono">{entry.reference}</td>
            <td>{entry.mode}<div>{entry.state}</div></td>
            <td>{entry.currencyCode} {entry.amount}</td>
            <td>{entry.paymentTransaction ? <>{entry.paymentTransaction.reference}<div>{entry.paymentTransaction.status}</div></> : 'Not linked'}</td>
            <td>{new Date(entry.updatedAt).toLocaleString()}</td>
            <td>{entry.supportCase ? <Link to={'/cases/' + entry.supportCase.caseId}>{entry.supportCase.reference}</Link>
              : can('cases:manage') ? <button className="btn sm primary" disabled={busy !== null} onClick={() => void openCase(entry)}>{busy === entry.id ? 'Opening...' : 'Open support case'}</button>
              : 'Awaiting authorized officer'}</td>
          </tr>)}</tbody>
        </table></div>
        <Pager page={data.page} pageSize={data.pageSize} total={data.total} onPage={setPage} />
      </>)}
    </div>
  );
}

interface CircleFinancialException {
  id: string;
  circleId: string;
  status: string;
  currencyCode: string | null;
  balanceMinor: string | null;
  withdrawalReservedMinor: string;
  pendingWithdrawals: number;
  openDisputes: number;
  activeSettlement: string | null;
}

function CircleFinancialExceptions() {
  const [page, setPage] = useState(1);
  const [revision, setRevision] = useState(0);
  const { data, loading, error } = useApi(
    () => api<Page<CircleFinancialException>>('/circle-financial-exceptions?page=' + page), [page, revision],
  );
  return (
    <div className="card" style={{ marginBottom: 16 }}>
      <div className="card-head">
        <h2>Circle financial exceptions</h2>
        <button className="btn sm" disabled={loading} onClick={() => setRevision(v => v + 1)}>Refresh</button>
      </div>
      <div className="card-pad">
        <p>Funded goals with open disputes, outstanding withdrawals or active settlements. Read-only financial oversight; no member lists or private dispute narratives. Amounts are in minor units. Withdrawal reservations and collective settlement holds must not be added together.</p>
        {error != null && <ErrorBox error={error} />}
      </div>
      {loading ? <Loading /> : !error && data && (data.items.length === 0 ? <Empty>No Circle financial exceptions.</Empty> : <>
        <div className="table-wrap"><table>
          <thead><tr><th>Goal reference</th><th>Status</th><th>Funded balance</th><th>Withdrawal reservations</th><th>Open disputes</th><th>Collective settlement</th></tr></thead>
          <tbody>{data.items.map(entry => <tr key={entry.id}>
            <td className="mono">{entry.id}</td>
            <td>{entry.status}</td>
            <td>{entry.balanceMinor === null ? 'Unavailable' : entry.currencyCode + ' ' + entry.balanceMinor}</td>
            <td>{entry.currencyCode ?? ''} {entry.withdrawalReservedMinor}<div>{entry.pendingWithdrawals} outstanding</div></td>
            <td>{entry.openDisputes}</td>
            <td>{entry.activeSettlement ?? 'None'}</td>
          </tr>)}</tbody>
        </table></div>
        <Pager page={data.page} pageSize={data.pageSize} total={data.total} onPage={setPage} />
      </>)}
    </div>
  );
}

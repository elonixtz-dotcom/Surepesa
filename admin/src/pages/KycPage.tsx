import { useEffect, useState } from 'react';
import { Link, useNavigate } from 'react-router-dom';
import { api, Page } from '../lib/api';
import { ago, humanize, when } from '../lib/format';
import { Badge, Empty, ErrorBox, Loading, PageHead, useApi } from '../components/ui';

interface KycItem {
  id: string;
  status: string;
  fullName: string;
  idType: string;
  idNumber: string;
  documents: number;
  stage: string;
  decisionSource: 'AUTOMATED' | 'MANUAL' | null;
  checks: Record<string, string>;
  autoOutcome: 'APPROVE' | 'REVIEW' | null;
  reasons: { code: string; detail: string }[];
  reviewedAt: string | null;
  rejectionReason: string | null;
  customer: { id: string; name: string; phoneNumber: string | null; status: string; kycTier: string } | null;
  business: { id: string; tradingName: string; merchantCode: string } | null;
  submittedAt: string;
}

/** The queues an officer works through. Each maps to API filters. */
const VIEWS = [
  { key: 'review', label: 'Needs review', query: 'status=PENDING' },
  { key: 'auto', label: 'Auto-approved', query: 'status=APPROVED&source=AUTOMATED' },
  { key: 'manual', label: 'Approved by officer', query: 'status=APPROVED&source=MANUAL' },
  { key: 'rejected', label: 'Rejected', query: 'status=REJECTED' },
  { key: 'suspended', label: 'Suspended users', query: 'status=APPROVED&suspended=1' },
] as const;

type ViewKey = (typeof VIEWS)[number]['key'];

export function KycPage() {
  const navigate = useNavigate();
  const [view, setView] = useState<ViewKey>('review');
  const [q, setQ] = useState('');
  const [query, setQuery] = useState('');
  useEffect(() => {
    const t = setTimeout(() => setQuery(q.trim()), 300);
    return () => clearTimeout(t);
  }, [q]);
  const v = VIEWS.find((x) => x.key === view)!;
  const { data, error, loading } = useApi(
    () => api<Page<KycItem>>(`/kyc?${v.query}${query ? `&q=${encodeURIComponent(query)}` : ''}`),
    [view, query],
  );

  return (
    <>
      <PageHead
        title="KYC / KYB review"
        subtitle={<>Clean cases are approved automatically; everything else waits here with the engine's reasons. <Link to="/kyc/reports">See reports</Link>.</>}
        actions={<input className="input" placeholder="Name, phone or ID number" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search" style={{ minWidth: 240 }} />}
      />
      <div className="seg" role="group" aria-label="Queue" style={{ marginBottom: 14, flexWrap: 'wrap' }}>
        {VIEWS.map((x) => (
          <button key={x.key} aria-pressed={view === x.key} onClick={() => setView(x.key)}>{x.label}</button>
        ))}
      </div>
      <div className="card">
        {error != null && <div className="card-pad"><ErrorBox error={error} /></div>}
        {loading && !data ? <Loading /> : data && data.items.length === 0 ? <Empty>Nothing in “{v.label.toLowerCase()}”{query ? ` matching “${query}”` : ''}.</Empty> : data && (
          <div className="table-wrap">
            <table>
              <thead><tr><th>Customer</th><th>Declared name</th><th>ID</th><th>Automated checks</th><th>Why</th><th>Decision</th><th>{view === 'review' ? 'Waiting' : 'When'}</th></tr></thead>
              <tbody>
                {data.items.map((k) => {
                  const at = view === 'review' ? k.submittedAt : k.reviewedAt ?? k.submittedAt;
                  return (
                    <tr key={k.id} className="clickable" onClick={() => navigate(`/kyc/${k.id}`)}>
                      <td>
                        <span className="party">
                          <span>{k.business?.tradingName ?? k.customer?.name ?? '—'}{k.customer?.status === 'SUSPENDED' && <> <Badge value="SUSPENDED" /></>}</span>
                          <small>{k.business ? `Business · ${k.business.merchantCode}` : k.customer?.phoneNumber}</small>
                        </span>
                      </td>
                      <td>{k.fullName}</td>
                      <td>{humanize(k.idType)}<div className="mono muted">{k.idNumber}</div></td>
                      <td>{Object.keys(k.checks ?? {}).length === 0 ? <span className="muted">Manual only</span> : (
                        <span style={{ display: 'flex', gap: 4, flexWrap: 'wrap' }}>
                          {Object.entries(k.checks).map(([kind, st]) => (
                            <span key={kind} title={`${humanize(kind)}: ${humanize(st)}`} className={`badge ${st === 'PASSED' ? 'good' : st === 'FAILED' ? 'bad' : 'warn'}`}>{humanize(kind).split(' ')[0]} {st === 'PASSED' ? '✓' : st === 'FAILED' ? '✗' : '?'}</span>
                          ))}
                        </span>
                      )}</td>
                      <td style={{ maxWidth: 280 }}>
                        {k.reasons.length > 0
                          ? <span title={k.reasons.map((r) => r.detail).join('\n')}>{k.reasons[0]!.detail}{k.reasons.length > 1 && <span className="muted"> +{k.reasons.length - 1} more</span>}</span>
                          : k.autoOutcome === 'APPROVE' ? <span className="muted">All rules met</span>
                          : k.rejectionReason ? <span>{k.rejectionReason}</span>
                          : <span className="muted">—</span>}
                      </td>
                      <td>
                        <Badge value={k.status} />
                        {k.decisionSource && <div className="muted" style={{ fontSize: 12 }}>{k.decisionSource === 'AUTOMATED' ? 'Automatic' : 'Officer'}</div>}
                      </td>
                      <td className="muted" title={when(at)}>{ago(at)}</td>
                    </tr>
                  );
                })}
              </tbody>
            </table>
          </div>
        )}
      </div>
      {data && data.total > data.items.length && <p className="muted" style={{ marginTop: 8, fontSize: 12 }}>Showing {data.items.length} of {data.total}. Search to narrow down.</p>}
    </>
  );
}

import { useState } from 'react';
import { Link } from 'react-router-dom';
import { api } from '../lib/api';
import { ErrorBox, Loading, PageHead, Stat, useApi } from '../components/ui';

interface DayCounts {
  day: string;
  autoApproved: number;
  referred: number;
  manualApproved: number;
  manualRejected: number;
  revoked: number;
  suspended: number;
  reactivated: number;
}

interface KycReport {
  days: number;
  series: DayCounts[];
  totals: Omit<DayCounts, 'day'>;
  autoApprovalRate: number | null;
  now: { pendingReview: number; suspendedUsers: number; pendingReactivations: number };
}

const SERIES: { key: keyof Omit<DayCounts, 'day'>; label: string; color: string }[] = [
  { key: 'autoApproved', label: 'Auto-approved', color: 'var(--good)' },
  { key: 'referred', label: 'Sent to review', color: 'var(--warn)' },
  { key: 'manualApproved', label: 'Officer approved', color: 'var(--info)' },
  { key: 'manualRejected', label: 'Officer rejected', color: 'var(--bad)' },
  { key: 'suspended', label: 'Suspended', color: 'var(--ink-2)' },
];

const PRESETS = [7, 30, 90];

const dayLabel = (iso: string) => new Intl.DateTimeFormat('en-GB', { day: '2-digit', month: 'short', timeZone: 'UTC' }).format(new Date(iso));

/** How automatic KYC is performing, and how much oversight it needed, day by day. */
export function KycReportsPage() {
  const [days, setDays] = useState(30);
  const { data: r, error, loading } = useApi(() => api<KycReport>(`/kyc/reports?days=${days}`), [days]);

  return (
    <>
      <PageHead
        title="KYC reports"
        subtitle={<>Automatic decisions, officer decisions and suspensions, by day (East Africa Time). <Link to="/kyc">Back to review</Link>.</>}
        actions={
          <div className="seg" role="group" aria-label="Period">
            {PRESETS.map((p) => <button key={p} aria-pressed={days === p} onClick={() => setDays(p)}>{p} days</button>)}
          </div>
        }
      />
      {error != null && <ErrorBox error={error} />}
      {loading && !r ? <div className="card"><Loading rows={6} /></div> : r && (
        <>
          <div className="grid cols-4" style={{ marginBottom: 16 }}>
            <Stat label="Auto-approved" value={r.totals.autoApproved} sub={r.autoApprovalRate == null ? 'No automatic decisions yet' : `${Math.round(r.autoApprovalRate * 100)}% of completed checks`} />
            <Stat label="Sent to review" value={r.totals.referred} sub={<><Link to="/kyc">{r.now.pendingReview}</Link> waiting now</>} />
            <Stat label="Officer decisions" value={r.totals.manualApproved + r.totals.manualRejected} sub={`${r.totals.manualApproved} approved · ${r.totals.manualRejected} rejected · ${r.totals.revoked} revoked`} />
            <Stat label="Suspended users" value={r.now.suspendedUsers} sub={<>{r.totals.suspended} suspended · {r.totals.reactivated} reactivated · <Link to="/reactivations">{r.now.pendingReactivations} awaiting approval</Link></>} />
          </div>
          <div className="card card-pad">
            <h2 style={{ marginBottom: 12 }}>Daily outcomes</h2>
            <StackedDays data={r.series} />
            <div className="table-wrap" style={{ marginTop: 16 }}>
              <table>
                <thead><tr><th>Day</th>{SERIES.map((s) => <th key={s.key} className="num">{s.label}</th>)}<th className="num">Reactivated</th></tr></thead>
                <tbody>
                  {[...r.series].reverse().filter((d) => SERIES.some((s) => d[s.key]) || d.reactivated).map((d) => (
                    <tr key={d.day}><td>{dayLabel(d.day)}</td>{SERIES.map((s) => <td key={s.key} className="num">{d[s.key]}</td>)}<td className="num">{d.reactivated}</td></tr>
                  ))}
                </tbody>
              </table>
            </div>
          </div>
        </>
      )}
    </>
  );
}

/** Stacked daily columns; hover a column for exact numbers. */
function StackedDays({ data }: { data: DayCounts[] }) {
  const [hover, setHover] = useState<number | null>(null);
  const W = 720, H = 200, pad = { t: 8, r: 8, b: 24, l: 32 };
  const totals = data.map((d) => SERIES.reduce((n, s) => n + d[s.key], 0));
  const max = Math.max(4, ...totals);
  const innerW = W - pad.l - pad.r, innerH = H - pad.t - pad.b;
  const band = innerW / data.length;
  const barW = Math.max(2, Math.min(18, band * 0.65));
  const scale = (v: number) => (v / max) * innerH;
  const labelEvery = Math.ceil(data.length / 8);
  return (
    <div className="chart" style={{ position: 'relative' }}>
      <svg viewBox={`0 0 ${W} ${H}`} role="img" aria-label="KYC outcomes per day">
        {[0, 0.5, 1].map((f) => (
          <g key={f}>
            <line className="grid-line" x1={pad.l} x2={W - pad.r} y1={pad.t + innerH - f * innerH} y2={pad.t + innerH - f * innerH} />
            <text className="axis-label" x={pad.l - 6} y={pad.t + innerH - f * innerH + 4} textAnchor="end">{Math.round(f * max)}</text>
          </g>
        ))}
        {data.map((d, i) => {
          let y = pad.t + innerH;
          const x = pad.l + i * band + (band - barW) / 2;
          return (
            <g key={d.day} onMouseEnter={() => setHover(i)} onMouseLeave={() => setHover(null)}>
              <rect x={pad.l + i * band} y={pad.t} width={band} height={innerH} fill="transparent" />
              {SERIES.map((s) => {
                const h = scale(d[s.key]);
                y -= h;
                return h > 0 ? <rect key={s.key} x={x} y={y} width={barW} height={h} fill={s.color} opacity={hover == null || hover === i ? 1 : 0.45} /> : null;
              })}
              {(data.length - 1 - i) % labelEvery === 0 && <text className="axis-label" x={x + barW / 2} y={H - 6} textAnchor="middle">{dayLabel(d.day)}</text>}
            </g>
          );
        })}
      </svg>
      <div className="legend" style={{ display: 'flex', gap: 14, flexWrap: 'wrap', fontSize: 12, marginTop: 6 }}>
        {SERIES.map((s) => <span key={s.key}><span style={{ display: 'inline-block', width: 10, height: 10, borderRadius: 2, background: s.color, marginRight: 5 }} />{s.label}</span>)}
      </div>
      {hover != null && (
        <div className="chart-tooltip" style={{ left: `${((pad.l + hover * band + band / 2) / W) * 100}%`, top: 0 }}>
          <strong>{dayLabel(data[hover]!.day)}</strong>
          {SERIES.map((s) => <div key={s.key}>{s.label}: {data[hover]![s.key]}</div>)}
        </div>
      )}
    </div>
  );
}

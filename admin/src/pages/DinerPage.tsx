import { useState } from 'react';
import { Link, useParams } from 'react-router-dom';
import { api, Page } from '../lib/api';
import { money, when } from '../lib/format';
import { Badge, Empty, ErrorBox, Loading, PageHead, Pager, Stat, useApi } from '../components/ui';

/** SurePesa Diner oversight: restaurants taking table orders and orders that need attention. */

interface DinerOrder {
  id: string; reference: string; status: string; stuck: 'UNCONFIRMED' | 'UNPAID' | null;
  total: string; currencyCode: string; table: string; items: number;
  business: { id: string; tradingName: string; merchantCode: string };
  createdAt: string; confirmedAt: string | null; servedAt: string | null; paidAt: string | null;
  cancelledAt: string | null; cancelReason: string | null;
  payment: { reference: string; status: string; transaction: { id: string; reference: string } | null } | null;
}
interface Overview {
  restaurants: number; activeTables: number;
  last24h: { orders: number; byStatus: Record<string, number>; paidOrders: number; paidTotal: string };
  thresholds: { unconfirmedAfterMinutes: number; unpaidAfterMinutes: number };
  needsAttention: DinerOrder[];
}
interface Restaurant {
  id: string; tradingName: string; merchantCode: string; region: string | null; isActive: boolean;
  tables: number; menuItems: number; orders24h: number; paid24h: string; needsAttention: number;
}
interface RestaurantDetail {
  id: string; tradingName: string; merchantCode: string;
  tables: { id: string; label: string; isActive: boolean }[];
  menu: { items: number; soldOut: number };
  orders: DinerOrder[];
}

const STATUS_LABEL: Record<string, string> = { PLACED: 'Placed', CONFIRMED: 'Being prepared', SERVED: 'Served', PAID: 'Paid', CANCELLED: 'Cancelled' };
const STUCK_LABEL = { UNCONFIRMED: 'Not confirmed', UNPAID: 'Served, unpaid' } as const;

function OrderTable({ orders, showRestaurant }: { orders: DinerOrder[]; showRestaurant: boolean }) {
  if (!orders.length) return <Empty>No orders.</Empty>;
  return <div className="table-wrap"><table>
    <thead><tr><th>Order</th>{showRestaurant && <th>Restaurant</th>}<th>Table</th><th>Items</th><th>Total</th><th>Status</th><th>Placed</th><th>Payment</th></tr></thead>
    <tbody>{orders.map(o => <tr key={o.id}>
      <td className="mono" style={{ whiteSpace: 'nowrap' }}>{o.reference}</td>
      {showRestaurant && <td><Link to={'/diner/' + o.business.id}>{o.business.tradingName}</Link></td>}
      <td>{o.table}</td>
      <td>{o.items}</td>
      <td>{money(o.total, o.currencyCode)}</td>
      <td><Badge value={o.status} label={STATUS_LABEL[o.status] ?? o.status}/>{o.stuck && <> <Badge value="PENDING" label={STUCK_LABEL[o.stuck]}/></>}{o.cancelReason && <div className="muted">{o.cancelReason}</div>}</td>
      <td>{when(o.createdAt)}</td>
      <td>{o.payment ? (o.payment.transaction ? <Link to={'/transactions/' + o.payment.transaction.id}>{o.payment.transaction.reference}</Link> : <><span className="mono">{o.payment.reference}</span> <Badge value={o.payment.status}/></>) : '—'}</td>
    </tr>)}</tbody>
  </table></div>;
}

export function DinerPage() {
  const [search, setSearch] = useState('');
  const [page, setPage] = useState(1);
  const overview = useApi(() => api<Overview>('/diner/overview'), []);
  const list = useApi(() => api<Page<Restaurant>>('/diner/restaurants?' + new URLSearchParams({ page: String(page), ...(search.trim() ? { q: search.trim() } : {}) })), [search, page]);
  const o = overview.data;
  return <>
    <PageHead title="Restaurants (Diner)" subtitle="Table ordering by QR code, paid through the SurePesa gateway. Restaurants run their own menus and orders; this view is read-only." actions={<button className="btn" onClick={() => { overview.reload(); list.reload(); }}>Refresh</button>}/>
    {overview.error != null ? <ErrorBox error={overview.error}/> : !o ? <Loading rows={2}/> : <>
      <div className="grid cols-4" style={{ marginBottom: 16 }}>
        <Stat label="Restaurants on Diner" value={o.restaurants} sub={`${o.activeTables} active tables`}/>
        <Stat label="Orders, last 24 h" value={o.last24h.orders} sub={`${o.last24h.byStatus.CANCELLED ?? 0} cancelled`}/>
        <Stat label="Paid bills, last 24 h" value={o.last24h.paidOrders} sub={money(o.last24h.paidTotal, 'TZS')}/>
        <Stat label="Need attention" value={o.needsAttention.length} sub={`unconfirmed > ${o.thresholds.unconfirmedAfterMinutes} min · unpaid > ${o.thresholds.unpaidAfterMinutes} min`}/>
      </div>
      <div className="card" style={{ marginBottom: 16 }}>
        <div className="card-pad"><h2>Orders that need attention</h2><p className="muted">Placed but never confirmed, or served and still unpaid, in the last 7 days. Contact the restaurant; SurePesa staff cannot change an order.</p></div>
        <OrderTable orders={o.needsAttention} showRestaurant/>
      </div>
    </>}
    <div className="card">
      <div className="card-pad toolbar"><input value={search} placeholder="Restaurant name or merchant code" aria-label="Search restaurants" onChange={e => { setSearch(e.target.value); setPage(1); }}/></div>
      {list.error != null ? <ErrorBox error={list.error}/> : list.loading || !list.data ? <Loading/> : list.data.items.length ? <>
        <div className="table-wrap"><table>
          <thead><tr><th>Restaurant</th><th>Region</th><th>Tables / menu</th><th>Orders 24 h</th><th>Paid 24 h</th><th>Attention</th><th>Acceptance</th></tr></thead>
          <tbody>{list.data.items.map(r => <tr key={r.id}>
            <td><Link to={'/diner/' + r.id}>{r.tradingName}</Link><div className="mono muted">{r.merchantCode}</div></td>
            <td>{r.region ?? '—'}</td>
            <td>{r.tables} / {r.menuItems}</td>
            <td>{r.orders24h}</td>
            <td>{money(r.paid24h, 'TZS')}</td>
            <td>{r.needsAttention ? <Badge value="PENDING" label={String(r.needsAttention)}/> : '—'}</td>
            <td><Badge value={r.isActive ? 'ACTIVE' : 'SUSPENDED'} label={r.isActive ? 'Active' : 'Paused'}/></td>
          </tr>)}</tbody>
        </table></div>
        <Pager page={list.data.page} pageSize={list.data.pageSize} total={list.data.total} onPage={setPage}/>
      </> : <Empty>No restaurants use Diner yet.</Empty>}
    </div>
  </>;
}

export function DinerRestaurantPage() {
  const { id } = useParams();
  const [status, setStatus] = useState('');
  const { data: r, error, loading, reload } = useApi(() => api<RestaurantDetail>('/diner/restaurants/' + id + (status ? '?status=' + status : '')), [id, status]);
  if (error != null) return <ErrorBox error={error}/>;
  if (loading || !r) return <Loading/>;
  const activeTables = r.tables.filter(t => t.isActive).length;
  return <>
    <PageHead title={r.tradingName} subtitle={<>{r.merchantCode} · Diner</>} actions={<><Link to="/diner" className="btn">Back</Link><Link to={'/merchants/' + r.id} className="btn">Merchant record</Link><button className="btn" onClick={reload}>Refresh</button></>}/>
    <div className="grid cols-3" style={{ marginBottom: 16 }}>
      <Stat label="Tables" value={r.tables.length} sub={`${activeTables} active`}/>
      <Stat label="Menu items" value={r.menu.items} sub={`${r.menu.soldOut} sold out`}/>
      <Stat label="Orders shown" value={r.orders.length} sub="most recent 50"/>
    </div>
    <div className="card">
      <div className="card-pad toolbar"><h2 style={{ margin: 0, flex: 1 }}>Orders</h2><select aria-label="Order status" value={status} onChange={e => setStatus(e.target.value)}><option value="">All statuses</option>{Object.entries(STATUS_LABEL).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></div>
      <OrderTable orders={r.orders} showRestaurant={false}/>
    </div>
  </>;
}

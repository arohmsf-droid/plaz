'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { AlertTriangle, PackageCheck, RefreshCw, Truck } from 'lucide-react';
import { CustomerDeliveryPodPanel } from '@/components/CustomerDeliveryPodPanel';
import { CustomerOrderPaymentPanel } from '@/components/CustomerOrderPaymentPanel';
import { CustomerOrderRevisions } from '@/components/CustomerOrderRevisions';
import {
  createBrowserSupabaseClient,
  fetchCustomerOrdersBundle,
  fetchDeliveryAuthorisations,
  fetchDeliveryPodRecords,
  fetchShipmentCustodyEvents,
  isSupabaseConfigured,
  type CustomerDeliveryAuthorisation,
  type CustomerOrderSummary,
  type CustomerPaymentSummary,
  type CustomerRefundSummary,
  type CustomerShipmentSummary,
  type DeliveryPodRecord,
  type ShipmentCustodyEvent,
} from '@plaz/api';

const SHIPMENT_STEPS = [
  'awaiting_seller_dropoff',
  'received_at_origin_hub',
  'inspected',
  'in_transit',
  'out_for_delivery',
  'delivered',
] as const;

export default function OrdersPage() {
  const [loading, setLoading] = useState(true);
  const [configured, setConfigured] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [orders, setOrders] = useState<CustomerOrderSummary[]>([]);
  const [shipments, setShipments] = useState<CustomerShipmentSummary[]>([]);
  const [payments, setPayments] = useState<CustomerPaymentSummary[]>([]);
  const [refunds, setRefunds] = useState<CustomerRefundSummary[]>([]);
  const [eventsByShip, setEventsByShip] = useState<Record<string, ShipmentCustodyEvent[]>>({});
  const [authByOrder, setAuthByOrder] = useState<Record<string, CustomerDeliveryAuthorisation>>({});
  const [podByOrder, setPodByOrder] = useState<Record<string, DeliveryPodRecord>>({});

  async function load() {
    if (!isSupabaseConfigured()) {
      setConfigured(false);
      setLoading(false);
      return;
    }
    setConfigured(true);
    setLoading(true);
    setError(null);
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError('Supabase client unavailable.');
      setLoading(false);
      return;
    }
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) {
      setError('Please sign in to view your orders, shipments, and payments.');
      setLoading(false);
      return;
    }
    const res = await fetchCustomerOrdersBundle(supabase);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to load orders.');
    } else {
      setOrders(res.data.orders);
      setShipments(res.data.shipments);
      setPayments(res.data.payments);
      setRefunds(res.data.refunds);
      const nextEvents: Record<string, ShipmentCustodyEvent[]> = {};
      await Promise.all(
        res.data.shipments.map(async (s) => {
          const ev = await fetchShipmentCustodyEvents(supabase, s.id);
          if (!ev.error && ev.data) {
            nextEvents[s.id] = ev.data;
          }
        }),
      );
      setEventsByShip(nextEvents);
      const orderIds = res.data.orders.map((o) => o.id);
      const [aRes, pRes] = await Promise.all([
        fetchDeliveryAuthorisations(supabase, orderIds),
        fetchDeliveryPodRecords(supabase, orderIds),
      ]);
      if (!aRes.error && aRes.data) {
        const aMap: Record<string, CustomerDeliveryAuthorisation> = {};
        for (const a of aRes.data) aMap[a.order_id] = a;
        setAuthByOrder(aMap);
      }
      if (!pRes.error && pRes.data) {
        const pMap: Record<string, DeliveryPodRecord> = {};
        for (const p of pRes.data) pMap[p.order_id] = p;
        setPodByOrder(pMap);
      }
    }
    setLoading(false);
  }

  useEffect(() => {
    void load();
  }, []);

  const shipmentByOrder = new Map<string, CustomerShipmentSummary>();
  for (const s of shipments) {
    if (!shipmentByOrder.has(s.order_id)) shipmentByOrder.set(s.order_id, s);
  }
  const paymentByOrder = new Map<string, CustomerPaymentSummary>();
  for (const p of payments) {
    if (!paymentByOrder.has(p.order_id)) paymentByOrder.set(p.order_id, p);
  }
  const refundsByOrder = new Map<string, CustomerRefundSummary[]>();
  for (const rf of refunds) {
    const existing = refundsByOrder.get(rf.order_id) ?? [];
    existing.push(rf);
    refundsByOrder.set(rf.order_id, existing);
  }

  return (
    <div className="space-y-4">
      <div className="plaz-panel flex flex-wrap items-center justify-between gap-3 p-6">
        <div>
          <h1 className="text-xl font-semibold text-white">My Orders &amp; Shipment Tracking</h1>
          <p className="mt-1 text-xs text-slate-400">
            Live RLS-scoped view across <code className="text-slate-200">orders</code>,{' '}
            <code className="text-slate-200">customer_shipment_summary</code>,{' '}
            <code className="text-slate-200">shipment_custody_events</code>, and{' '}
            <code className="text-slate-200">customer_payments_view</code>.
          </p>
        </div>
        {configured && (
          <button
            type="button"
            onClick={() => void load()}
            className="inline-flex items-center gap-1.5 rounded border border-white/15 bg-white/5 px-3 py-1.5 text-xs text-slate-200 hover:bg-white/10"
          >
            <RefreshCw className="h-3.5 w-3.5" /> Refresh
          </button>
        )}
      </div>

      {!configured ? (
        <div className="plaz-panel p-6 text-xs text-slate-300">
          Supabase Cloud environment is not linked yet.
        </div>
      ) : loading ? (
        <div className="plaz-panel p-6 text-xs text-slate-400">Loading your orders...</div>
      ) : error ? (
        <div className="plaz-panel space-y-2 border-rose-400/30 p-6 text-xs text-rose-200">
          <div>{error}</div>
          <Link href="/login?next=/orders" className="inline-block text-sky-300 underline">
            Sign in to customer account
          </Link>
        </div>
      ) : orders.length === 0 ? (
        <div className="plaz-panel p-6 text-xs text-slate-400">
          No orders yet. Once you place an order, live hub-and-spoke tracking and payment status appear here.
        </div>
      ) : (
        <div className="space-y-3">
          <CustomerOrderRevisions onChanged={load} />
          {orders.map((ord) => {
            const ship = shipmentByOrder.get(ord.id);
            const pay = paymentByOrder.get(ord.id);
            const events = ship ? (eventsByShip[ship.id] ?? []) : [];
            const isException = ship?.status === 'exception' || ship?.status === 'returned';
            const activeStepIdx = ship
              ? SHIPMENT_STEPS.indexOf(ship.status as (typeof SHIPMENT_STEPS)[number])
              : -1;

            return (
              <div key={ord.id} className="plaz-panel space-y-2.5 p-5 text-xs">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div className="flex items-center gap-2 font-semibold text-white">
                    <PackageCheck className="h-4 w-4 text-emerald-400" />
                    <span>{ord.order_number}</span>
                    <span className="rounded bg-white/10 px-2 py-0.5 text-[10px] text-slate-200">
                      {ord.status}
                    </span>
                  </div>
                  <div className="font-semibold text-white">₹{Number(ord.grand_total_inr).toFixed(2)}</div>
                </div>
                <div className="flex flex-wrap gap-4 text-[11px] text-slate-300">
                  <span>Type: {ord.order_type}</span>
                  <span>Payment: {pay ? `${pay.status} (${pay.gateway_name})` : 'pending'}</span>
                  {ship && (
                    <span className="inline-flex items-center gap-1 text-sky-200">
                      <Truck className="h-3.5 w-3.5" />
                      {ship.tracking_number} · {ship.status}
                    </span>
                  )}
                </div>

                {ship && isException && (
                  <div className="flex items-center gap-2 rounded border border-amber-400/30 bg-amber-500/10 p-2.5 text-[11px] text-amber-100">
                    <AlertTriangle className="h-4 w-4 shrink-0" />
                    <span>
                      Delivery {ship.status}:{' '}
                      {events.at(-1)?.note ?? 'Our operations team is reviewing this shipment.'}
                    </span>
                  </div>
                )}

                {ship && activeStepIdx >= 0 && (
                  <div className="flex flex-wrap gap-1.5 pt-1">
                    {SHIPMENT_STEPS.map((st, idx) => (
                      <span
                        key={st}
                        className={
                          idx <= activeStepIdx
                            ? 'rounded border border-emerald-400/40 bg-emerald-500/15 px-2 py-0.5 text-[10px] text-emerald-200'
                            : 'rounded border border-white/10 bg-white/5 px-2 py-0.5 text-[10px] text-slate-500'
                        }
                      >
                        {st.replaceAll('_', ' ')}
                      </span>
                    ))}
                  </div>
                )}

                {events.length > 0 && (
                  <div className="space-y-1 border-t border-white/5 pt-2 text-[11px] text-slate-400">
                    {events.map((ev) => (
                      <div key={ev.id}>
                        <span className="text-slate-200">{ev.to_status.replaceAll('_', ' ')}</span>
                        {ev.note ? ` — ${ev.note}` : ''}
                      </div>
                    ))}
                  </div>
                )}

                <CustomerOrderPaymentPanel
                  orderId={ord.id}
                  orderStatus={ord.status}
                  payment={pay}
                  onRefresh={load}
                />

                {(refundsByOrder.get(ord.id) ?? []).length > 0 && (
                  <div className="space-y-1 rounded border border-sky-400/20 bg-sky-500/5 p-2.5 text-[11px] text-slate-200">
                    <div className="font-semibold text-sky-200">Refund Details (read-only)</div>
                    {(refundsByOrder.get(ord.id) ?? []).map((rf) => (
                      <div key={rf.id} className="flex flex-wrap items-center justify-between gap-2">
                        <span>
                          <strong>₹{Number(rf.amount_inr).toFixed(2)}</strong> ·{' '}
                          <span className="rounded border border-white/15 px-1.5 py-0.5 text-[10px]">
                            {rf.status}
                          </span>{' '}
                          — {rf.reason}
                        </span>
                        <span className="text-[10px] text-slate-400">
                          {rf.completed_at
                            ? `Completed ${new Date(rf.completed_at).toLocaleString()}`
                            : `Requested ${new Date(rf.created_at).toLocaleString()}`}
                        </span>
                      </div>
                    ))}
                  </div>
                )}

                <CustomerDeliveryPodPanel
                  orderId={ord.id}
                  orderStatus={ord.status}
                  authorisation={authByOrder[ord.id]}
                  pod={podByOrder[ord.id]}
                  onChanged={load}
                />
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

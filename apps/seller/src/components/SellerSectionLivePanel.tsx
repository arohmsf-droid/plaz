'use client';

import { useCallback, useEffect, useState } from 'react';
import { Bell, Check, RefreshCw } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchSellerOrderSummary,
  fetchSellerSettlements,
  fetchUserNotifications,
  isSupabaseConfigured,
  markNotificationRead,
  type NotificationRow,
  type SellerOrderSummaryRow,
  type SellerSettlementRow,
} from '@plaz/api';

interface Props {
  section: string;
}

export function SellerSectionLivePanel({ section }: Props) {
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [orders, setOrders] = useState<SellerOrderSummaryRow[]>([]);
  const [settlements, setSettlements] = useState<SellerSettlementRow[]>([]);
  const [notifications, setNotifications] = useState<NotificationRow[]>([]);
  const [configured, setConfigured] = useState(false);

  const shouldShow =
    section === 'orders' || section === 'earnings' || section === 'acceptance' || section === 'production';

  const load = useCallback(async () => {
    if (!shouldShow) return;
    if (!isSupabaseConfigured()) {
      setConfigured(false);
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
    if (section === 'earnings') {
      const [stlRes, notifRes] = await Promise.all([
        fetchSellerSettlements(supabase),
        fetchUserNotifications(supabase),
      ]);
      if (stlRes.error) setError(stlRes.error);
      else setSettlements(stlRes.data ?? []);
      if (notifRes.data) setNotifications(notifRes.data);
    } else {
      const [ordRes, notifRes] = await Promise.all([
        fetchSellerOrderSummary(supabase),
        fetchUserNotifications(supabase),
      ]);
      if (ordRes.error) setError(ordRes.error);
      else setOrders(ordRes.data ?? []);
      if (notifRes.data) setNotifications(notifRes.data);
    }
    setLoading(false);
  }, [section, shouldShow]);

  useEffect(() => {
    void load();
  }, [load]);

  async function handleMarkRead(id: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await markNotificationRead(supabase, id);
    if (res.error) {
      setError(res.error);
      return;
    }
    setNotifications((prev) =>
      prev.map((n) => (n.id === id ? { ...n, read_at: res.data?.readAt ?? new Date().toISOString() } : n)),
    );
  }

  if (!shouldShow) return null;

  return (
    <div className="space-y-4">
      <div className="plaz-panel space-y-3 p-5 text-xs">
        <div className="flex items-center justify-between gap-2">
          <div className="font-semibold text-white">
            {section === 'earnings'
              ? 'Live Settlement Statements (seller_settlements)'
              : 'Live Seller Orders (seller_order_summary view — zero raw orders PII)'}
          </div>
          {configured && (
            <button
              type="button"
              onClick={() => void load()}
              className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10"
            >
              <RefreshCw className="h-3 w-3" /> Refresh
            </button>
          )}
        </div>

        {!configured ? (
          <div className="text-slate-400">Connect Supabase Cloud to load live seller records.</div>
        ) : loading ? (
          <div className="text-slate-400">Loading records...</div>
        ) : error ? (
          <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">
            {error}
          </div>
        ) : section === 'earnings' ? (
          settlements.length === 0 ? (
            <div className="text-slate-400">No settlement statements generated yet.</div>
          ) : (
            <div className="space-y-2">
              {settlements.map((s) => (
                <div
                  key={s.id}
                  className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3"
                >
                  <div>
                    <div className="font-medium text-white">{s.settlement_number}</div>
                    <div className="text-[11px] text-slate-400">
                      {s.period_start} → {s.period_end} · Gross: ₹{Number(s.gross_order_value_inr ?? 0).toFixed(2)} · Commission: ₹{Number(s.commissions_inr ?? 0).toFixed(2)} · Fee: ₹{Number(s.seller_platform_fees_inr ?? 0).toFixed(2)} · Delivery share: ₹{Number(s.seller_delivery_shares_inr ?? 0).toFixed(2)} · Refunds: ₹{Number(s.refunds_deducted_inr).toFixed(2)}
                    </div>
                    {s.hold_reason && (
                      <div className="text-[11px] text-amber-300">Hold reason: {s.hold_reason}</div>
                    )}
                  </div>
                  <div className="text-right">
                    <div className="font-semibold text-white">₹{Number(s.net_payout_inr).toFixed(2)}</div>
                    <div className="text-[10px] uppercase tracking-wide text-sky-300">{s.status}</div>
                  </div>
                </div>
              ))}
            </div>
          )
        ) : orders.length === 0 ? (
          <div className="text-slate-400">No seller orders found for this account yet.</div>
        ) : (
          <div className="space-y-2">
            {orders.map((o) => (
              <div
                key={o.order_item_id}
                className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3"
              >
                <div>
                  <div className="font-medium text-white">
                    {o.order_number} · {o.product_name_snapshot} (×{o.quantity})
                  </div>
                  <div className="text-[11px] text-slate-400">
                    Destination: {o.delivery_city ?? '—'}, {o.delivery_state ?? '—'} {o.delivery_postal_code ?? ''}
                  </div>
                </div>
                <div className="text-right">
                  <div className="font-semibold text-white">₹{Number(o.line_subtotal_inr).toFixed(2)}</div>
                  <div className="text-[10px] uppercase tracking-wide text-emerald-300">
                    {o.fulfilment_status}
                  </div>
                </div>
              </div>
            ))}
          </div>
        )}
      </div>

      {configured && notifications.length > 0 && (
        <div className="plaz-panel space-y-2 p-5 text-xs">
          <div className="flex items-center gap-2 font-semibold text-white">
            <Bell className="h-4 w-4 text-amber-300" />
            <span>Recent Alerts (read_at-only guard)</span>
          </div>
          {notifications.slice(0, 5).map((n) => (
            <div
              key={n.id}
              className="flex items-start justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 p-2.5"
            >
              <div>
                <div className="font-medium text-white">{n.title}</div>
                <div className="text-[11px] text-slate-400">{n.body}</div>
              </div>
              {n.read_at ? (
                <span className="text-[10px] text-emerald-300">Read</span>
              ) : (
                <button
                  type="button"
                  onClick={() => void handleMarkRead(n.id)}
                  className="inline-flex shrink-0 items-center gap-1 rounded border border-white/15 bg-white/5 px-2 py-0.5 text-[10px] text-slate-200 hover:bg-white/10"
                >
                  <Check className="h-3 w-3" /> Mark read
                </button>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

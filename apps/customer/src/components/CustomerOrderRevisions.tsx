'use client';

import { useCallback, useEffect, useState } from 'react';
import { AlertCircle, CheckCircle2, RefreshCw, XCircle } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchOrderRevisions,
  isSupabaseConfigured,
  respondToOrderRevision,
  type OrderRevisionRow,
} from '@plaz/api';

export interface CustomerOrderRevisionsProps {
  onChanged?: () => void | Promise<void>;
}

export function CustomerOrderRevisions({ onChanged }: CustomerOrderRevisionsProps = {}) {
  const [rows, setRows] = useState<OrderRevisionRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const res = await fetchOrderRevisions(supabase);
    if (res.error) setError(res.error);
    else setRows(res.data ?? []);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function decide(revId: string, decision: 'accept' | 'cancel') {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(revId);
    setError(null);
    setMsg(null);
    const res = await respondToOrderRevision(supabase, revId, decision);
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to submit revision decision.');
      return;
    }
    setMsg(
      decision === 'accept'
        ? `Revised order accepted (payable: ₹${Number(res.data.payable_amount_inr ?? 0).toFixed(2)}).`
        : `Order cancelled (${res.data.inventory_released_units ?? 0} reserved units released).`,
    );
    await load();
    if (onChanged) await onChanged();
  }

  if (loading || (!error && rows.length === 0)) return null;

  return (
    <div className="plaz-panel space-y-3 border-amber-400/25 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <AlertCircle className="h-4 w-4 text-amber-400" />
          <span>Order Revisions &amp; Confirmations ({rows.length})</span>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>
      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}
      <div className="space-y-2.5">
        {rows.map((r) => (
          <div key={r.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <div>
                Order <code className="text-sky-200">{r.order_id}</code> · Rev #{r.revision_number} ·{' '}
                {r.accepted_units} accepted / {r.rejected_units} unavailable
              </div>
              <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                {r.status}
              </span>
            </div>
            <div className="flex flex-wrap gap-4 text-[11px] text-slate-300">
              <span>Subtotal: ₹{Number(r.revised_subtotal_inr).toFixed(2)}</span>
              <span>GST: ₹{Number(r.revised_tax_inr).toFixed(2)}</span>
              <span>Platform Fee: ₹{Number(r.revised_platform_fee_inr).toFixed(2)}</span>
              <span>Delivery: ₹{Number(r.revised_delivery_charge_inr).toFixed(2)}</span>
              <strong className="text-white">Revised Total: ₹{Number(r.revised_grand_total_inr).toFixed(2)}</strong>
            </div>
            {r.status === 'awaiting_customer' && (
              <div className="flex flex-wrap gap-2 pt-1">
                <button
                  type="button"
                  disabled={busyId === r.id}
                  onClick={() => void decide(r.id, 'accept')}
                  className="inline-flex items-center gap-1 rounded bg-emerald-600 px-3 py-1.5 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                >
                  <CheckCircle2 className="h-3.5 w-3.5" /> Accept Revised Order
                </button>
                <button
                  type="button"
                  disabled={busyId === r.id}
                  onClick={() => void decide(r.id, 'cancel')}
                  className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-3 py-1.5 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                >
                  <XCircle className="h-3.5 w-3.5" /> Cancel Order
                </button>
              </div>
            )}
          </div>
        ))}
      </div>
    </div>
  );
}

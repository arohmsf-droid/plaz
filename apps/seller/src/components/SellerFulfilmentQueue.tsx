'use client';

import { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, RefreshCw, XCircle } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchOrderRevisions,
  fetchSellerFulfilmentGroups,
  isSupabaseConfigured,
  respondToFulfilmentGroup,
  type FulfilmentDecision,
  type FulfilmentGroupRow,
  type OrderRevisionRow,
} from '@plaz/api';

export function SellerFulfilmentQueue() {
  const [rows, setRows] = useState<FulfilmentGroupRow[]>([]);
  const [revisionsByOrder, setRevisionsByOrder] = useState<Record<string, OrderRevisionRow[]>>({});
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [reasonByGroup, setReasonByGroup] = useState<Record<string, string>>({});
  const [qtyByItem, setQtyByItem] = useState<Record<string, string>>({});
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
    const res = await fetchSellerFulfilmentGroups(supabase);
    if (res.error) setError(res.error);
    else {
      const list = res.data ?? [];
      setRows(list);
      const qInit: Record<string, string> = {};
      for (const g of list) {
        for (const it of g.items) {
          qInit[it.id] = String(it.accepted_quantity ?? it.quantity);
        }
      }
      setQtyByItem(qInit);
      const orderIds = Array.from(new Set(list.map((g) => g.order_id)));
      if (orderIds.length > 0) {
        const revRes = await fetchOrderRevisions(supabase, orderIds);
        if (!revRes.error && revRes.data) {
          const map: Record<string, OrderRevisionRow[]> = {};
          for (const rev of revRes.data) {
            const bucket = map[rev.order_id] ?? [];
            bucket.push(rev);
            map[rev.order_id] = bucket;
          }
          setRevisionsByOrder(map);
        }
      } else {
        setRevisionsByOrder({});
      }
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function act(group: FulfilmentGroupRow, decision: FulfilmentDecision) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(group.id);
    setError(null);
    setMsg(null);
    const itemDecisions =
      decision === 'partially_accepted'
        ? group.items.map((it) => ({
            order_item_id: it.id,
            accepted_quantity: Math.max(0, Math.min(it.quantity, Math.floor(Number(qtyByItem[it.id] ?? 0)))),
          }))
        : undefined;
    const res = await respondToFulfilmentGroup(
      supabase,
      group.id,
      decision,
      reasonByGroup[group.id] ?? '',
      itemDecisions,
    );
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to update fulfilment group.');
      return;
    }
    setMsg(
      `Fulfilment group updated: ${res.data.acceptance_status} (${res.data.accepted_units} accepted, ${res.data.rejected_units} rejected, ${res.data.inventory_released_units} reserved stock released).`,
    );
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="text-sm font-semibold text-white">Seller Acceptance Queue ({rows.length})</div>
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
      {loading ? (
        <div className="text-slate-400">Loading fulfilment groups...</div>
      ) : rows.length === 0 ? (
        <div className="text-slate-400">No incoming fulfilment groups yet.</div>
      ) : (
        <div className="space-y-3">
          {rows.map((g) => {
            const isPending = g.acceptance_status === 'pending';
            return (
              <div key={g.id} className="space-y-2.5 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    Order <code className="text-sky-200">{g.order_id}</code>
                  </div>
                  <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                    {g.acceptance_status}
                  </span>
                </div>
                <div className="space-y-1.5 border-t border-white/5 pt-2">
                  {g.items.map((it) => (
                    <div key={it.id} className="flex flex-wrap items-center justify-between gap-2 text-slate-300">
                      <span>
                        {it.product_name_snapshot} — Ordered: <strong>{it.quantity}</strong> ({it.fulfilment_status})
                      </span>
                      {isPending ? (
                        <label className="flex items-center gap-1 text-[11px]">
                          <span>Accept qty</span>
                          <input
                            type="number"
                            min={0}
                            max={it.quantity}
                            value={qtyByItem[it.id] ?? String(it.quantity)}
                            onChange={(e) => setQtyByItem((prev) => ({ ...prev, [it.id]: e.target.value }))}
                            className="w-16 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-0.5 text-white"
                          />
                        </label>
                      ) : (
                        <span className="text-[11px] text-slate-400">
                          Accepted: {it.accepted_quantity ?? '—'} · Rejected: {it.rejected_quantity ?? '—'}
                        </span>
                      )}
                    </div>
                  ))}
                </div>
                {g.rejected_reason && (
                  <div className="text-[11px] text-amber-200">Reason: {g.rejected_reason}</div>
                )}
                {(() => {
                  const revs = revisionsByOrder[g.order_id] ?? [];
                  if (revs.length === 0) return null;
                  return (
                    <div className="space-y-1 rounded border border-sky-400/20 bg-sky-500/5 p-2.5 text-[11px] text-slate-300">
                      <div className="font-semibold text-sky-200">
                        Order Revisions ({revs.length})
                      </div>
                      {revs.map((rev) => (
                        <div key={rev.id} className="flex flex-wrap items-center justify-between gap-2">
                          <span>
                            Rev #{rev.revision_number} · <strong>{rev.status}</strong> · {rev.accepted_units}{' '}
                            accepted / {rev.rejected_units} rejected · Total ₹
                            {Number(rev.revised_grand_total_inr).toFixed(2)}
                            {rev.customer_note ? ` — "${rev.customer_note}"` : ''}
                          </span>
                          <span className="text-[10px] text-slate-400">
                            {new Date(rev.created_at).toLocaleString()}
                          </span>
                        </div>
                      ))}
                    </div>
                  );
                })()}
                {isPending && (
                  <div className="flex flex-col gap-2 pt-1 sm:flex-row">
                    <input
                      placeholder="Reason (min 5 chars required for reject or partial accept)"
                      value={reasonByGroup[g.id] ?? ''}
                      onChange={(e) => setReasonByGroup((prev) => ({ ...prev, [g.id]: e.target.value }))}
                      className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                    />
                    <div className="flex flex-wrap gap-1.5">
                      <button
                        type="button"
                        disabled={busyId === g.id}
                        onClick={() => void act(g, 'accepted')}
                        className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                      >
                        <CheckCircle2 className="h-3.5 w-3.5" /> Accept All
                      </button>
                      <button
                        type="button"
                        disabled={busyId === g.id}
                        onClick={() => void act(g, 'partially_accepted')}
                        className="rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                      >
                        Partial Accept
                      </button>
                      <button
                        type="button"
                        disabled={busyId === g.id}
                        onClick={() => void act(g, 'rejected')}
                        className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                      >
                        <XCircle className="h-3.5 w-3.5" /> Reject
                      </button>
                    </div>
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

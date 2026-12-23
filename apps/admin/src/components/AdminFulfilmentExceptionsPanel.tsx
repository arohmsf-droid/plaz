'use client';

import { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, RefreshCw } from 'lucide-react';
import {
  adminResolveFulfilmentException,
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  type AdminExceptionDecision,
} from '@plaz/api';

interface ExceptionRow {
  id: string;
  order_id: string;
  seller_id: string;
  acceptance_status: string;
  rejected_reason: string | null;
  created_at: string;
}

export function AdminFulfilmentExceptionsPanel() {
  const [rows, setRows] = useState<ExceptionRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [reasonById, setReasonById] = useState<Record<string, string>>({});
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
    const { data, error: qErr } = await supabase
      .from('order_fulfilment_groups')
      .select('id,order_id,seller_id,acceptance_status,rejected_reason,created_at')
      .in('acceptance_status', ['rejected', 'partially_accepted', 'overdue', 'recovery_in_progress'])
      .order('updated_at', { ascending: false })
      .limit(50);
    if (qErr) setError(qErr.message);
    else setRows((data ?? []) as ExceptionRow[]);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function resolve(id: string, decision: AdminExceptionDecision) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(id);
    setError(null);
    setMsg(null);
    const res = await adminResolveFulfilmentException(supabase, id, decision, reasonById[id] ?? '');
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to resolve fulfilment exception.');
      return;
    }
    setReasonById((prev) => ({ ...prev, [id]: '' }));
    setMsg(`Exception updated to ${res.data.acceptance_status}.`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-3 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <AlertTriangle className="h-4 w-4 text-amber-400" />
          <span>Fulfilment Exceptions Queue ({rows.length})</span>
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
      {loading ? (
        <div className="text-slate-400">Loading exceptions...</div>
      ) : rows.length === 0 ? (
        <div className="text-slate-400">No rejected or partial fulfilment exceptions pending.</div>
      ) : (
        <div className="space-y-2.5">
          {rows.map((r) => (
            <div key={r.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div>
                  Order <code className="text-sky-200">{r.order_id}</code> · Seller <code className="text-slate-400">{r.seller_id}</code>
                </div>
                <span className="rounded border border-amber-400/30 bg-amber-500/15 px-2 py-0.5 text-[10px] text-amber-100">
                  {r.acceptance_status}
                </span>
              </div>
              {r.rejected_reason && <div className="text-[11px] text-slate-300">Note: {r.rejected_reason}</div>}
              <div className="flex flex-col gap-2 sm:flex-row">
                <input
                  placeholder="Resolution note (min 5 characters)"
                  value={reasonById[r.id] ?? ''}
                  onChange={(e) => setReasonById((prev) => ({ ...prev, [r.id]: e.target.value }))}
                  className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                />
                <div className="flex gap-1.5">
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void resolve(r.id, 'recovery_in_progress')}
                    className="rounded border border-sky-400/30 bg-sky-500/15 px-2.5 py-1 text-sky-100 hover:bg-sky-500/25 disabled:opacity-50"
                  >
                    Mark Recovery
                  </button>
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void resolve(r.id, 'cancelled_refunded')}
                    className="rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                  >
                    Mark Cancelled
                  </button>
                </div>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

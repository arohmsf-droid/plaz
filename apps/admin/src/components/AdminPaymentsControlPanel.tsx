'use client';

import { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, Clock, CreditCard, History, RefreshCw } from 'lucide-react';
import {
  adminFetchOrderPaymentHistory,
  adminFetchReconciliationExceptions,
  adminResolveReconciliationException,
  adminSearchPayments,
  createBrowserSupabaseClient,
  expireStalePaymentAttempts,
  isSupabaseConfigured,
  type AdminPaymentAttemptRow,
  type ReconciliationExceptionRow,
} from '@plaz/api';

export function AdminPaymentsControlPanel() {
  const [payments, setPayments] = useState<AdminPaymentAttemptRow[]>([]);
  const [exceptions, setExceptions] = useState<ReconciliationExceptionRow[]>([]);
  const [statusFilter, setStatusFilter] = useState('all');
  const [orderFilter, setOrderFilter] = useState('');
  const [fromDate, setFromDate] = useState('');
  const [toDate, setToDate] = useState('');
  const [excFilter, setExcFilter] = useState('all');
  const [targetStatus, setTargetStatus] = useState<Record<string, 'investigating' | 'resolved' | 'waived'>>({});
  const [notesById, setNotesById] = useState<Record<string, string>>({});

  // Order-level payment attempt history drawer state
  const [historyOrderId, setHistoryOrderId] = useState<string | null>(null);
  const [historyRows, setHistoryRows] = useState<AdminPaymentAttemptRow[]>([]);

  // Explicit confirmation dialog state before batch stale-attempt expiry
  const [confirmExpiryOpen, setConfirmExpiryOpen] = useState(false);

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
    if (!supabase) {
      setLoading(false);
      return;
    }
    setLoading(true);
    setError(null);
    const [pRes, eRes] = await Promise.all([
      adminSearchPayments(supabase, {
        status: statusFilter,
        orderId: orderFilter,
        fromDate: fromDate || undefined,
        toDate: toDate || undefined,
      }),
      adminFetchReconciliationExceptions(supabase, excFilter),
    ]);
    if (pRes.error) setError(pRes.error);
    else setPayments(pRes.data ?? []);
    if (eRes.error) setError((prev) => prev ?? eRes.error);
    else setExceptions(eRes.data ?? []);
    setLoading(false);
  }, [statusFilter, orderFilter, fromDate, toDate, excFilter]);

  useEffect(() => {
    void load();
  }, [load]);

  async function openHistory(orderId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setError(null);
    const res = await adminFetchOrderPaymentHistory(supabase, orderId);
    if (res.error) {
      setError(res.error);
      return;
    }
    setHistoryOrderId(orderId);
    setHistoryRows(res.data ?? []);
  }

  async function runStaleCleanup() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setConfirmExpiryOpen(false);
    setBusyId('stale');
    setError(null);
    setMsg(null);
    const res = await expireStalePaymentAttempts(supabase);
    setBusyId(null);
    if (res.error || !res.data) setError(res.error ?? 'Failed to expire stale attempts.');
    else setMsg(`Expired ${res.data.expired_count} stale initiated payment attempt(s).`);
    await load();
  }

  async function resolveException(exc: ReconciliationExceptionRow) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(exc.id);
    setError(null);
    setMsg(null);
    const res = await adminResolveReconciliationException(
      supabase,
      exc.id,
      targetStatus[exc.id] ?? 'investigating',
      notesById[exc.id] ?? '',
    );
    setBusyId(null);
    if (res.error || !res.data) setError(res.error ?? 'Failed to update reconciliation exception.');
    else setMsg(`Exception ${exc.id.slice(0, 8)} moved ${res.data.from_status} → ${res.data.to_status}.`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-5 p-5 text-xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <CreditCard className="h-4 w-4 text-sky-400" />
          <span>Payment Attempts &amp; Reconciliation Exceptions</span>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={busyId === 'stale'}
            onClick={() => setConfirmExpiryOpen(true)}
            className="inline-flex items-center gap-1 rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
          >
            <Clock className="h-3.5 w-3.5" /> Expire Stale Attempts
          </button>
          <button
            type="button"
            onClick={() => void load()}
            className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
          >
            <RefreshCw className="h-3.5 w-3.5" /> Refresh
          </button>
        </div>
      </div>

      {confirmExpiryOpen && (
        <div className="space-y-2 rounded border border-amber-400/40 bg-amber-500/10 p-3 text-amber-100">
          <div className="font-semibold">Confirm Batch Stale-Attempt Expiry</div>
          <p>
            Only expired <code>initiated</code> payment attempts (<code>expires_at &lt;= now</code>)
            will be changed to <code>failed</code>. No captured, authorized, or refunded payments or
            financial ledger entries will be modified.
          </p>
          <div className="flex items-center gap-2">
            <button
              type="button"
              disabled={busyId === 'stale'}
              onClick={() => void runStaleCleanup()}
              className="rounded bg-amber-600 px-3 py-1 font-medium text-white hover:bg-amber-500 disabled:opacity-50"
            >
              Confirm &amp; Expire Stale Attempts
            </button>
            <button
              type="button"
              onClick={() => setConfirmExpiryOpen(false)}
              className="rounded border border-white/15 bg-white/5 px-3 py-1 text-slate-200 hover:bg-white/10"
            >
              Cancel
            </button>
          </div>
        </div>
      )}

      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}

      <div className="space-y-3">
        <div className="flex flex-wrap items-center gap-2">
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
          >
            <option value="all">All statuses</option>
            <option value="initiated">initiated</option>
            <option value="authorized">authorized</option>
            <option value="captured">captured</option>
            <option value="failed">failed</option>
            <option value="partially_refunded">partially_refunded</option>
            <option value="refunded">refunded</option>
          </select>
          <input
            placeholder="Filter by Order UUID"
            value={orderFilter}
            onChange={(e) => setOrderFilter(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
          />
          <label className="flex items-center gap-1 text-[11px] text-slate-400">
            <span>From</span>
            <input
              type="date"
              value={fromDate}
              onChange={(e) => setFromDate(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
            />
          </label>
          <label className="flex items-center gap-1 text-[11px] text-slate-400">
            <span>To</span>
            <input
              type="date"
              value={toDate}
              onChange={(e) => setToDate(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
            />
          </label>
        </div>

        {loading ? (
          <div className="text-slate-400">Loading payment attempts...</div>
        ) : payments.length === 0 ? (
          <div className="text-slate-400">No payment attempts match the current filter.</div>
        ) : (
          <div className="space-y-1.5">
            {payments.map((p) => {
              const expired =
                p.status === 'initiated' &&
                p.expires_at !== null &&
                new Date(p.expires_at).getTime() <= Date.now();
              return (
                <div
                  key={p.id}
                  className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 px-3 py-2"
                >
                  <div>
                    <code className="text-sky-200">{p.id.slice(0, 8)}</code> · Order{' '}
                    <code className="text-slate-300">{p.order_id.slice(0, 8)}</code> ·{' '}
                    ₹{Number(p.amount_inr).toFixed(2)} ({p.gateway_name})
                  </div>
                  <div className="flex items-center gap-2">
                    {expired && (
                      <span className="rounded bg-amber-500/20 px-2 py-0.5 text-[10px] text-amber-200">
                        expired
                      </span>
                    )}
                    <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                      {p.status}
                    </span>
                    <button
                      type="button"
                      onClick={() => void openHistory(p.order_id)}
                      className="inline-flex items-center gap-1 text-[10px] text-sky-300 underline"
                    >
                      <History className="h-3 w-3" /> History
                    </button>
                  </div>
                </div>
              );
            })}
          </div>
        )}

        {historyOrderId && (
          <div className="space-y-2 rounded border border-sky-400/30 bg-sky-500/5 p-3">
            <div className="flex items-center justify-between">
              <div className="font-semibold text-white">
                Payment Attempt History for Order <code className="text-sky-200">{historyOrderId}</code>
              </div>
              <button
                type="button"
                onClick={() => setHistoryOrderId(null)}
                className="text-[11px] text-slate-300 underline"
              >
                Close
              </button>
            </div>
            {historyRows.length === 0 ? (
              <div className="text-slate-400">No attempts recorded for this order.</div>
            ) : (
              <div className="space-y-1.5 text-[11px]">
                {historyRows.map((h) => (
                  <div
                    key={h.id}
                    className="rounded border border-white/10 bg-plaz-navy-950/70 p-2 text-slate-300"
                  >
                    <div className="flex flex-wrap justify-between gap-2">
                      <span>
                        <code className="text-white">{h.id.slice(0, 8)}</code> · <strong>{h.status}</strong> · ₹
                        {Number(h.amount_inr).toFixed(2)} {h.currency}
                      </span>
                      <span>Created: {new Date(h.created_at).toLocaleString('en-IN')}</span>
                    </div>
                    <div className="mt-1 flex flex-wrap gap-3 text-[10px] text-slate-400">
                      <span>Gateway Order: {h.gateway_order_id ?? '—'}</span>
                      <span>Revision: {h.revision_id ? h.revision_id.slice(0, 8) : 'original'}</span>
                      <span>Expires: {h.expires_at ? new Date(h.expires_at).toLocaleString('en-IN') : '—'}</span>
                      {h.captured_at && <span>Captured: {new Date(h.captured_at).toLocaleString('en-IN')}</span>}
                      {h.failed_at && <span>Failed: {new Date(h.failed_at).toLocaleString('en-IN')}</span>}
                    </div>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </div>

      <div className="space-y-3 border-t border-white/10 pt-4">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-1.5 font-semibold text-white">
            <AlertTriangle className="h-4 w-4 text-amber-300" />
            <span>Reconciliation Exceptions ({exceptions.length})</span>
          </div>
          <select
            value={excFilter}
            onChange={(e) => setExcFilter(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
          >
            <option value="all">All</option>
            <option value="open">open</option>
            <option value="investigating">investigating</option>
            <option value="resolved">resolved</option>
            <option value="waived">waived</option>
          </select>
        </div>

        {exceptions.length === 0 ? (
          <div className="text-slate-400">No reconciliation exceptions found.</div>
        ) : (
          <div className="space-y-2.5">
            {exceptions.map((ex) => {
              const isTerminal = ex.status === 'resolved' || ex.status === 'waived';
              return (
                <div key={ex.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <strong className="text-white">{ex.exception_type}</strong> ({ex.severity})
                    </div>
                    <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                      {ex.status}
                    </span>
                  </div>
                  <div className="text-slate-300">{ex.description}</div>
                  {ex.resolution_notes && (
                    <div className="text-[11px] text-emerald-200">Notes: {ex.resolution_notes}</div>
                  )}
                  {!isTerminal && (
                    <div className="flex flex-col gap-2 sm:flex-row">
                      <select
                        value={targetStatus[ex.id] ?? 'investigating'}
                        onChange={(e) =>
                          setTargetStatus((prev) => ({
                            ...prev,
                            [ex.id]: e.target.value as 'investigating' | 'resolved' | 'waived',
                          }))
                        }
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        {ex.status === 'open' && <option value="investigating">investigating</option>}
                        <option value="resolved">resolved</option>
                        <option value="waived">waived</option>
                      </select>
                      <input
                        placeholder="Mandatory resolution notes (min 10 chars)"
                        value={notesById[ex.id] ?? ''}
                        onChange={(e) => setNotesById((prev) => ({ ...prev, [ex.id]: e.target.value }))}
                        className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                      />
                      <button
                        type="button"
                        disabled={busyId === ex.id}
                        onClick={() => void resolveException(ex)}
                        className="rounded bg-sky-600 px-3 py-1 font-medium text-white hover:bg-sky-500 disabled:opacity-50"
                      >
                        Update Status
                      </button>
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}

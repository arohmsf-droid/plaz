'use client';

import { useCallback, useEffect, useState } from 'react';
import { Activity, RefreshCw, RotateCcw } from 'lucide-react';
import {
  adminFetchSettlementBatches,
  adminFetchWebhookQueue,
  adminRequeueWebhookEvent,
  adminTriggerRecoveryWorker,
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  type GatewaySettlementBatchRow,
  type WebhookEventQueueRow,
} from '@plaz/api';

export function AdminReconciliationPanel() {
  const [events, setEvents] = useState<WebhookEventQueueRow[]>([]);
  const [batches, setBatches] = useState<GatewaySettlementBatchRow[]>([]);
  const [statusFilter, setStatusFilter] = useState('all');
  const [reasonById, setReasonById] = useState<Record<string, string>>({});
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
    const [eRes, bRes] = await Promise.all([
      adminFetchWebhookQueue(supabase, statusFilter),
      adminFetchSettlementBatches(supabase),
    ]);
    if (eRes.error) setError(eRes.error);
    else setEvents(eRes.data ?? []);
    if (bRes.error) setError((prev) => prev ?? bRes.error);
    else setBatches(bRes.data ?? []);
    setLoading(false);
  }, [statusFilter]);

  useEffect(() => {
    void load();
  }, [load]);

  async function requeue(ev: WebhookEventQueueRow) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(ev.id);
    setError(null);
    setMsg(null);
    const res = await adminRequeueWebhookEvent(supabase, ev.id, reasonById[ev.id] ?? '');
    setBusyId(null);
    if (res.error) setError(res.error);
    else setMsg(`Webhook event ${ev.gateway_event_id} requeued for recovery.`);
    await load();
  }

  async function runWorker() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId('worker');
    setError(null);
    setMsg(null);
    const res = await adminTriggerRecoveryWorker(supabase);
    setBusyId(null);
    if (res.error || !res.data) setError(res.error ?? 'Recovery worker invocation failed.');
    else {
      setMsg(
        `Recovery run complete: expired=${String(res.data.expiredPayments ?? 0)}, claimed=${String(res.data.claimedEvents ?? 0)}, processed=${String(res.data.processed ?? 0)}, deadLettered=${String(res.data.deadLettered ?? 0)}.`,
      );
    }
    await load();
  }

  return (
    <div className="plaz-panel space-y-5 p-5 text-xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Activity className="h-4 w-4 text-emerald-400" />
          <span>Webhook Recovery Queue &amp; Reconciliation Batches</span>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={busyId === 'worker'}
            onClick={() => void runWorker()}
            className="inline-flex items-center gap-1 rounded border border-emerald-400/30 bg-emerald-500/15 px-2.5 py-1 text-emerald-100 hover:bg-emerald-500/25 disabled:opacity-50"
          >
            <RotateCcw className="h-3.5 w-3.5" /> Run Recovery Worker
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

      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}

      <div className="space-y-3">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <span className="font-semibold text-white">Webhook Events ({events.length})</span>
          <select
            value={statusFilter}
            onChange={(e) => setStatusFilter(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
          >
            <option value="all">All</option>
            <option value="received">received</option>
            <option value="processing">processing</option>
            <option value="failed">failed</option>
            <option value="dead_letter">dead_letter</option>
            <option value="processed">processed</option>
            <option value="ignored">ignored</option>
            <option value="rejected_signature">rejected_signature</option>
          </select>
        </div>

        {loading ? (
          <div className="text-slate-400">Loading webhook queue...</div>
        ) : events.length === 0 ? (
          <div className="text-slate-400">No webhook events in the queue.</div>
        ) : (
          <div className="space-y-2">
            {events.map((ev) => {
              const canRequeue =
                ev.signature_valid &&
                (ev.processing_status === 'failed' || ev.processing_status === 'dead_letter');
              return (
                <div key={ev.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <code className="text-sky-200">{ev.gateway_event_id}</code> · {ev.event_type} · Attempts:{' '}
                      {ev.attempt_count}/{ev.max_attempts}
                    </div>
                    <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                      {ev.processing_status}
                    </span>
                  </div>
                  {ev.next_retry_at && (
                    <div className="text-[11px] text-slate-400">
                      Next retry: {new Date(ev.next_retry_at).toLocaleString('en-IN')}
                    </div>
                  )}
                  {ev.error_message && (
                    <div className="text-[11px] text-amber-200">Error: {ev.error_message}</div>
                  )}
                  {canRequeue && (
                    <div className="flex flex-col gap-2 sm:flex-row">
                      <input
                        placeholder="Mandatory requeue reason (min 10 chars)"
                        value={reasonById[ev.id] ?? ''}
                        onChange={(e) => setReasonById((prev) => ({ ...prev, [ev.id]: e.target.value }))}
                        className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                      />
                      <button
                        type="button"
                        disabled={busyId === ev.id}
                        onClick={() => void requeue(ev)}
                        className="rounded bg-amber-600 px-3 py-1 font-medium text-white hover:bg-amber-500 disabled:opacity-50"
                      >
                        Requeue Event
                      </button>
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        )}
      </div>

      <div className="space-y-2 border-t border-white/10 pt-4">
        <div className="font-semibold text-white">Reconciliation Batches ({batches.length})</div>
        {batches.length === 0 ? (
          <div className="text-slate-400">No reconciliation batches recorded yet.</div>
        ) : (
          <div className="space-y-1.5">
            {batches.map((b) => (
              <div
                key={b.id}
                className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 px-3 py-2"
              >
                <div>
                  <code className="text-sky-200">{b.batch_reference}</code> · {b.period_start} → {b.period_end} ·
                  Matched: {String(b.metadata_json?.matched_count ?? 0)} · Exceptions:{' '}
                  {String(b.metadata_json?.exception_count ?? 0)}
                </div>
                <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                  {b.status}
                </span>
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}

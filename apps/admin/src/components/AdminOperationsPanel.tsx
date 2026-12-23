'use client';

import { useState } from 'react';
import { Gavel, Play, RefreshCw, ShieldAlert } from 'lucide-react';
import {
  adminFetchBackgroundJobs,
  adminGenerateSettlement,
  adminLegalRestoreEvidence,
  adminLegalRestrictEvidence,
  adminProcessRefund,
  adminResolveHeldSettlement,
  adminTriggerExpiryAlerts,
  adminTriggerLegalEraseWorker,
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  type BackgroundJobSummary,
  type HeldSettlementDecision,
} from '@plaz/api';

type EvidenceTable =
  | 'seller_documents'
  | 'lab_reports'
  | 'quality_inspections'
  | 'seller_media'
  | 'customer_disclosures'
  | 'product_images'
  | 'order_evidence';

interface Props {
  section: string;
}

export function AdminOperationsPanel({ section }: Props) {
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);

  // Settlement fields
  const [sellerId, setSellerId] = useState('');
  const [periodStart, setPeriodStart] = useState('2026-12-01');
  const [periodEnd, setPeriodEnd] = useState('2026-12-22');
  const [settlementId, setSettlementId] = useState('');
  const [decision, setDecision] = useState<HeldSettlementDecision>('hold_pending_recovery');
  const [reason, setReason] = useState('');
  const [resolutionNotes, setResolutionNotes] = useState('');

  // Refund fields
  const [refundId, setRefundId] = useState('');

  // Legal hold/restore fields (00025 parity across all 7 tables)
  const [evTable, setEvTable] = useState<EvidenceTable>('product_images');
  const [evId, setEvId] = useState('');
  const [evOrderRef, setEvOrderRef] = useState('');

  // Background jobs monitor
  const [jobs, setJobs] = useState<BackgroundJobSummary[]>([]);

  const showSettlement = section === 'settlements' || section === 'approvals';
  const showRefund = section === 'disputes' || section === 'reports' || section === 'approvals';
  const showLegal = ['disclosures', 'kyc', 'lab-reports', 'seller-media', 'products', 'orders'].includes(section);
  const showOps = section === 'audit-logs' || section === 'compliance' || showLegal;

  if (!showSettlement && !showRefund && !showLegal && !showOps) return null;

  async function run<T>(fn: () => Promise<{ data: T | null; error: string | null }>, label: string) {
    if (!isSupabaseConfigured()) {
      setErr('Supabase Cloud is not configured.');
      return;
    }
    setBusy(true);
    setMsg(null);
    setErr(null);
    const res = await fn();
    if (res.error) setErr(`${label}: ${res.error}`);
    else setMsg(`${label}: ${JSON.stringify(res.data)}`);
    setBusy(false);
  }

  async function loadJobs() {
    if (!isSupabaseConfigured()) {
      setErr('Supabase Cloud is not configured.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setErr(null);
    const res = await adminFetchBackgroundJobs(supabase);
    if (res.error) setErr(res.error);
    else setJobs(res.data ?? []);
    setBusy(false);
  }

  return (
    <div className="space-y-4">
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-3 text-xs text-emerald-100">{msg}</div>}
      {err && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-3 text-xs text-rose-100">{err}</div>}

      {showSettlement && (
        <div className="plaz-panel space-y-3 p-5 text-xs">
          <div className="font-semibold text-white">Settlement RPC Actions (Milestone A1 + Maker-Checker)</div>
          <div className="grid gap-2 sm:grid-cols-4">
            <input
              placeholder="Seller UUID"
              value={sellerId}
              onChange={(e) => setSellerId(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
            <input
              type="date"
              value={periodStart}
              onChange={(e) => setPeriodStart(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
            <input
              type="date"
              value={periodEnd}
              onChange={(e) => setPeriodEnd(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
            <button
              type="button"
              disabled={busy || !sellerId.trim()}
              onClick={() => {
                const supabase = createBrowserSupabaseClient();
                if (!supabase) return;
                void run(
                  () => adminGenerateSettlement(supabase, { sellerId: sellerId.trim(), periodStart, periodEnd }),
                  'settlements-generate',
                );
              }}
              className="inline-flex items-center justify-center gap-1 rounded bg-blue-600 px-3 py-1.5 font-medium text-white hover:bg-blue-500 disabled:opacity-50"
            >
              <Play className="h-3 w-3" /> Generate Settlement
            </button>
          </div>
          <div className="space-y-2 border-t border-white/10 pt-3">
            <div className="grid gap-2 sm:grid-cols-3">
              <input
                placeholder="Held Settlement UUID"
                value={settlementId}
                onChange={(e) => setSettlementId(e.target.value)}
                className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
              />
              <select
                value={decision}
                onChange={(e) => setDecision(e.target.value as HeldSettlementDecision)}
                className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
              >
                <option value="hold_pending_recovery">hold_pending_recovery</option>
                <option value="seller_remitted_offline">seller_remitted_offline</option>
                <option value="waived_writeoff">waived_writeoff</option>
                <option value="manual_adjustment_resolved">manual_adjustment_resolved</option>
                <option value="disputed">disputed</option>
              </select>
              <input
                placeholder="Review reason (min 5 chars)"
                value={reason}
                onChange={(e) => setReason(e.target.value)}
                className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
              />
            </div>
            <div className="flex flex-col gap-2 sm:flex-row">
              <textarea
                rows={2}
                placeholder="Mandatory resolution notes (min 10 chars, audit-logged)"
                value={resolutionNotes}
                onChange={(e) => setResolutionNotes(e.target.value)}
                className="flex-1 rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
              />
              <button
                type="button"
                disabled={
                  busy ||
                  !settlementId.trim() ||
                  reason.trim().length < 5 ||
                  resolutionNotes.trim().length < 10
                }
                onClick={() => {
                  const supabase = createBrowserSupabaseClient();
                  if (!supabase) return;
                  void run(
                    () =>
                      adminResolveHeldSettlement(supabase, {
                        settlementId: settlementId.trim(),
                        decision,
                        reason: reason.trim(),
                        resolutionNotes: resolutionNotes.trim(),
                      }),
                    'resolve_held_settlement',
                  );
                }}
                className="self-end rounded border border-amber-400/40 bg-amber-500/20 px-4 py-2 font-medium text-amber-100 hover:bg-amber-500/30 disabled:opacity-50"
              >
                Resolve Hold
              </button>
            </div>
          </div>
        </div>
      )}

      {showRefund && (
        <div className="plaz-panel flex flex-wrap items-center gap-2 p-5 text-xs">
          <span className="font-semibold text-white">Refund Processor (claim_and_record_refund):</span>
          <input
            placeholder="Approved Refund UUID"
            value={refundId}
            onChange={(e) => setRefundId(e.target.value)}
            className="min-w-[240px] rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
          />
          <button
            type="button"
            disabled={busy || !refundId.trim()}
            onClick={() => {
              const supabase = createBrowserSupabaseClient();
              if (!supabase) return;
              void run(
                () => adminProcessRefund(supabase, { refundId: refundId.trim() }),
                'refunds-process',
              );
            }}
            className="rounded bg-blue-600 px-3 py-1.5 font-medium text-white hover:bg-blue-500 disabled:opacity-50"
          >
            Claim / Queue Refund
          </button>
        </div>
      )}

      {showLegal && (
        <div className="plaz-panel space-y-3 p-5 text-xs">
          <div className="flex items-center gap-2 font-semibold text-white">
            <Gavel className="h-4 w-4 text-rose-300" />
            <span>Legal Hold &amp; Restore Controls (Migration 00025 — super_admin only)</span>
          </div>
          <div className="grid gap-2 sm:grid-cols-4">
            <select
              value={evTable}
              onChange={(e) => setEvTable(e.target.value as EvidenceTable)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            >
              <option value="product_images">product_images</option>
              <option value="order_evidence">order_evidence</option>
              <option value="seller_documents">seller_documents</option>
              <option value="lab_reports">lab_reports</option>
              <option value="quality_inspections">quality_inspections</option>
              <option value="seller_media">seller_media</option>
              <option value="customer_disclosures">customer_disclosures</option>
            </select>
            <input
              placeholder="Record UUID"
              value={evId}
              onChange={(e) => setEvId(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
            <input
              placeholder="Legal/Order Ref (optional)"
              value={evOrderRef}
              onChange={(e) => setEvOrderRef(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
            <input
              placeholder="Reason (min 10 chars)"
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-white"
            />
          </div>
          <div className="flex flex-wrap gap-2">
            <button
              type="button"
              disabled={busy || !evId.trim() || reason.trim().length < 10}
              onClick={() => {
                const supabase = createBrowserSupabaseClient();
                if (!supabase) return;
                void run(
                  () =>
                    adminLegalRestrictEvidence(supabase, {
                      table: evTable,
                      id: evId.trim(),
                      reason: reason.trim(),
                      orderRef: evOrderRef.trim() || undefined,
                    }),
                  'legal_restrict_evidence',
                );
              }}
              className="inline-flex items-center gap-1 rounded bg-rose-600 px-3 py-1.5 font-medium text-white hover:bg-rose-500 disabled:opacity-50"
            >
              <ShieldAlert className="h-3.5 w-3.5" /> Apply Legal Hold
            </button>
            {evTable !== 'customer_disclosures' && (
              <button
                type="button"
                disabled={busy || !evId.trim() || reason.trim().length < 10}
                onClick={() => {
                  const supabase = createBrowserSupabaseClient();
                  if (!supabase) return;
                  void run(
                    () =>
                      adminLegalRestoreEvidence(supabase, {
                        table: evTable,
                        id: evId.trim(),
                        reason: reason.trim(),
                      }),
                    'legal_restore_evidence',
                  );
                }}
                className="rounded border border-white/15 bg-white/5 px-3 py-1.5 text-slate-200 hover:bg-white/10 disabled:opacity-50"
              >
                Lift Hold (Fail-Closed)
              </button>
            )}
          </div>
        </div>
      )}

      {showOps && (
        <div className="plaz-panel space-y-3 p-5 text-xs">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <span className="font-semibold text-white">Background Jobs &amp; Worker Triggers</span>
            <div className="flex flex-wrap gap-2">
              <button
                type="button"
                disabled={busy}
                onClick={() => {
                  const supabase = createBrowserSupabaseClient();
                  if (!supabase) return;
                  void run(() => adminTriggerExpiryAlerts(supabase), 'verification-expiry-alerts');
                }}
                className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
              >
                Run Expiry Alerts
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={() => {
                  const supabase = createBrowserSupabaseClient();
                  if (!supabase) return;
                  void run(() => adminTriggerLegalEraseWorker(supabase), 'media-legal-erase-worker');
                }}
                className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
              >
                Drain Legal Erasure Queue
              </button>
              <button
                type="button"
                disabled={busy}
                onClick={() => void loadJobs()}
                className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
              >
                <RefreshCw className="h-3 w-3" /> Load Jobs
              </button>
            </div>
          </div>
          {jobs.length > 0 && (
            <div className="space-y-1.5">
              {jobs.map((j) => (
                <div
                  key={j.id}
                  className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 px-3 py-2 text-[11px]"
                >
                  <span className="text-white">{j.job_type} · {j.dedup_key ?? j.id.slice(0, 8)}</span>
                  <span className="text-slate-300">
                    {j.status} ({j.attempts}/{j.max_attempts})
                    {j.last_error ? ` — ${j.last_error}` : ''}
                  </span>
                </div>
              ))}
            </div>
          )}
        </div>
      )}
    </div>
  );
}

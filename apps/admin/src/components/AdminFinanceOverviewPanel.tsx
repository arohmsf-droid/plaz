'use client';

import { useCallback, useEffect, useState } from 'react';
import { Download, RefreshCw, ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  escapeSafeCsvCell,
  fetchFinanceOverviewSummary,
  isSupabaseConfigured,
  type FinanceOverviewSummary,
} from '@plaz/api';

export function AdminFinanceOverviewPanel() {
  const [summary, setSummary] = useState<FinanceOverviewSummary | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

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
    const res = await fetchFinanceOverviewSummary(supabase);
    if (res.error) setError(res.error);
    else setSummary(res.data);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  function exportCsv() {
    if (!summary) return;
    const rows: unknown[][] = [
      ['Metric', 'Value_INR_Or_Count'],
      ['gross_captured_inr', summary.grossCapturedInr.toFixed(2)],
      ['gateway_fee_inr', summary.gatewayFeeInr.toFixed(2)],
      ['gateway_tax_inr', summary.gatewayTaxInr.toFixed(2)],
      ['refunds_in_batches_inr', summary.refundsInBatchesInr.toFixed(2)],
      ['net_settled_inr', summary.netSettledInr.toFixed(2)],
      ['seller_payable_inr', summary.sellerPayableInr.toFixed(2)],
      ['held_settlements_count', summary.heldSettlementsCount],
      ['open_exceptions_count', summary.openExceptionsCount],
      ['critical_exceptions_count', summary.criticalExceptionsCount],
      ...Object.entries(summary.refundsByStatus).map(([st, v]) => [
        `refund_${st}_amount_inr`,
        v.amountInr.toFixed(2),
      ]),
    ];
    const csv = rows.map((r) => r.map(escapeSafeCsvCell).join(',')).join('\n');
    const blob = new Blob([csv], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `plaz-finance-overview-${new Date().toISOString().slice(0, 10)}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <ShieldCheck className="h-4 w-4 text-emerald-400" />
          <span>Finance Overview &amp; Gross-to-Net Summary (Read-Only)</span>
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={!summary}
            onClick={exportCsv}
            className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
          >
            <Download className="h-3.5 w-3.5" /> Export Safe CSV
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
      {summary?.truncated && (
        <div className="rounded border border-amber-400/30 bg-amber-500/10 p-2.5 text-amber-100">
          Warning: One or more finance tables reached the 10,000-row per-table aggregation ceiling (20 pages × 500 rows). Totals shown below may be incomplete — run SQL/RPC aggregation before using these figures for accounting close.
        </div>
      )}

      {loading ? (
        <div className="text-slate-400">Loading finance summary...</div>
      ) : !summary ? (
        <div className="text-slate-400">No finance summary available yet.</div>
      ) : (
        <div className="space-y-3">
          <div className="grid gap-3 sm:grid-cols-4">
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Gross Captured</div>
              <div className="mt-1 text-base font-semibold text-white">₹{summary.grossCapturedInr.toFixed(2)}</div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Gateway Fees + GST</div>
              <div className="mt-1 text-base font-semibold text-amber-200">
                ₹{(summary.gatewayFeeInr + summary.gatewayTaxInr).toFixed(2)}
              </div>
              <div className="text-[10px] text-slate-500">
                Fee ₹{summary.gatewayFeeInr.toFixed(2)} · GST ₹{summary.gatewayTaxInr.toFixed(2)}
              </div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Net Settled</div>
              <div className="mt-1 text-base font-semibold text-emerald-300">₹{summary.netSettledInr.toFixed(2)}</div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Seller Payable</div>
              <div className="mt-1 text-base font-semibold text-sky-200">₹{summary.sellerPayableInr.toFixed(2)}</div>
              <div className="text-[10px] text-slate-500">Held: {summary.heldSettlementsCount}</div>
            </div>
          </div>

          <div className="flex flex-wrap gap-4 text-[11px] text-slate-300">
            <span>
              Open Exceptions: <strong className="text-amber-200">{summary.openExceptionsCount}</strong> (Critical:{' '}
              <strong className="text-rose-300">{summary.criticalExceptionsCount}</strong>)
            </span>
            {Object.entries(summary.refundsByStatus).map(([st, v]) => (
              <span key={st}>
                Refunds ({st}): <strong>{v.count}</strong> (₹{v.amountInr.toFixed(2)})
              </span>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}

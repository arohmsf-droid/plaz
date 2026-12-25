'use client';

import { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, RefreshCw, ShieldAlert, ShieldCheck, XCircle } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface AdminDocRow {
  id: string;
  seller_id: string;
  document_scope: string;
  document_type: string;
  document_number: string | null;
  status: string;
  scan_status: string;
  rejection_reason: string | null;
  version: number;
  created_at: string;
}

function maskDocNumber(val: string | null): string {
  if (!val) return '—';
  const trimmed = val.trim();
  if (trimmed.length <= 4) return '••••';
  return `${'•'.repeat(Math.min(8, trimmed.length - 4))}${trimmed.slice(-4)}`;
}

export function AdminKycReviewPanel() {
  const [rows, setRows] = useState<AdminDocRow[]>([]);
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
      .from('seller_documents')
      .select('id,seller_id,document_scope,document_type,document_number,status,scan_status,rejection_reason,version,created_at')
      .order('created_at', { ascending: false })
      .limit(100);
    if (qErr) setError(qErr.message);
    else setRows((data ?? []) as AdminDocRow[]);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function decide(row: AdminDocRow, action: 'approve' | 'reject' | 'more_info') {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const reason = (reasonById[row.id] ?? '').trim();
    if (action === 'approve' && row.scan_status !== 'clean') {
      setError(`Cannot approve document until malware scan_status is "clean" (current: ${row.scan_status}).`);
      return;
    }
    if ((action === 'reject' || action === 'more_info') && reason.length < 5) {
      setError(`Provide a clear note (min 5 characters) for ${action}.`);
      return;
    }
    setBusyId(row.id);
    setError(null);
    setMsg(null);
    const { data: rpcRes, error: rpcErr } = await supabase.rpc('review_seller_document', {
      p_document_id: row.id,
      p_action: action,
      p_note: reason || null,
    });
    setBusyId(null);
    if (rpcErr) {
      setError(rpcErr.message);
      return;
    }
    const nextStatus = (rpcRes as { status?: string } | null)?.status ?? action;
    setReasonById((prev) => ({ ...prev, [row.id]: '' }));
    setMsg(`Document ${row.document_type} marked ${nextStatus} (audited).`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="text-sm font-semibold text-white">KYC &amp; Compliance Review Queue ({rows.length})</div>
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
        <div className="text-slate-400">Loading documents...</div>
      ) : rows.length === 0 ? (
        <div className="text-slate-400">No seller KYC or compliance documents submitted yet.</div>
      ) : (
        <div className="space-y-3">
          {rows.map((r) => (
            <div key={r.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="space-x-2">
                  <span className="font-semibold text-white">{r.document_type}</span>
                  <span className="text-slate-400">{r.document_scope}</span>
                  <span className="text-slate-400">No.: {maskDocNumber(r.document_number)}</span>
                  <code className="text-[10px] text-sky-200">{r.id}</code>
                </div>
                <div className="flex gap-1.5 text-[10px]">
                  <span
                    className={`inline-flex items-center gap-1 rounded border px-2 py-0.5 ${
                      r.scan_status === 'clean'
                        ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200'
                        : 'border-amber-400/30 bg-amber-500/15 text-amber-200'
                    }`}
                  >
                    {r.scan_status === 'clean' ? <ShieldCheck className="h-3 w-3" /> : <ShieldAlert className="h-3 w-3" />}
                    scan: {r.scan_status}
                  </span>
                  <span className="rounded border border-white/15 px-2 py-0.5 text-slate-200">
                    {r.status}
                  </span>
                </div>
              </div>
              {r.rejection_reason && (
                <div className="text-[11px] text-rose-200">Rejection reason: {r.rejection_reason}</div>
              )}
              <div className="flex flex-col gap-2 sm:flex-row">
                <input
                  placeholder="Rejection reason (min 5 characters required to reject)"
                  value={reasonById[r.id] ?? ''}
                  onChange={(e) => setReasonById((prev) => ({ ...prev, [r.id]: e.target.value }))}
                  className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                />
                <div className="flex gap-1.5">
                  <button
                    type="button"
                    disabled={busyId === r.id || r.scan_status !== 'clean'}
                    title={r.scan_status !== 'clean' ? 'Approval requires scan_status = clean' : undefined}
                    onClick={() => void decide(r, 'approve')}
                    className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-40"
                  >
                    <CheckCircle2 className="h-3.5 w-3.5" /> Approve
                  </button>
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void decide(r, 'more_info')}
                    className="rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                  >
                    More Info
                  </button>
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void decide(r, 'reject')}
                    className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                  >
                    <XCircle className="h-3.5 w-3.5" /> Reject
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

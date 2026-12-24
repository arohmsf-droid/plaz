'use client';

import { useCallback, useEffect, useState } from 'react';
import { FileText, RefreshCw, ShieldAlert, ShieldCheck } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface SellerDocumentRow {
  id: string;
  document_scope: string;
  document_type: string;
  document_number: string | null;
  status: string;
  scan_status: string;
  rejection_reason: string | null;
  version: number;
  created_at: string;
}

function maskDocumentNumber(val: string | null): string {
  if (!val) return '—';
  const trimmed = val.trim();
  if (trimmed.length <= 4) return '••••';
  return `${'•'.repeat(Math.min(8, trimmed.length - 4))}${trimmed.slice(-4)}`;
}

function statusPill(status: string): string {
  if (status === 'approved' || status === 'clean') {
    return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  }
  if (status === 'rejected' || status === 'quarantined' || status === 'scan_failed') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function SellerDocumentsList() {
  const [rows, setRows] = useState<SellerDocumentRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) {
      setError('Sign in required to view submitted documents.');
      setLoading(false);
      return;
    }
    const { data: seller, error: sErr } = await supabase
      .from('sellers')
      .select('id')
      .eq('user_id', userData.user.id)
      .maybeSingle();
    if (sErr) {
      setError(sErr.message);
      setLoading(false);
      return;
    }
    if (!seller?.id) {
      setRows([]);
      setLoading(false);
      return;
    }
    // Intentionally excludes raw storage_path from browser display
    const { data, error: qErr } = await supabase
      .from('seller_documents')
      .select('id,document_scope,document_type,document_number,status,scan_status,rejection_reason,version,created_at')
      .eq('seller_id', seller.id)
      .order('created_at', { ascending: false })
      .limit(50);
    if (qErr) setError(qErr.message);
    else setRows((data ?? []) as SellerDocumentRow[]);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  return (
    <div className="plaz-panel space-y-3 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <FileText className="h-4 w-4 text-sky-400" />
          <span>Submitted KYC &amp; Compliance Documents ({rows.length})</span>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      {error && (
        <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">
          {error}
        </div>
      )}

      {loading ? (
        <div className="text-slate-400">Loading submitted documents...</div>
      ) : rows.length === 0 ? (
        <div className="text-slate-400">No KYC or compliance documents submitted yet.</div>
      ) : (
        <div className="space-y-2.5">
          {rows.map((r) => (
            <div
              key={r.id}
              className="space-y-1.5 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5"
            >
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div className="flex flex-wrap items-center gap-2">
                  <span className="font-semibold text-white">{r.document_type}</span>
                  <span className="rounded border border-white/10 px-1.5 py-0.5 text-[10px] text-slate-300">
                    {r.document_scope}
                  </span>
                  <span className="text-slate-400">No.: {maskDocumentNumber(r.document_number)}</span>
                  <span className="text-slate-500">v{r.version}</span>
                </div>
                <div className="flex flex-wrap gap-1.5 text-[10px]">
                  <span className={`inline-flex items-center gap-1 rounded border px-2 py-0.5 ${statusPill(r.scan_status)}`}>
                    {r.scan_status === 'clean' ? <ShieldCheck className="h-3 w-3" /> : <ShieldAlert className="h-3 w-3" />}
                    scan: {r.scan_status}
                  </span>
                  <span className={`rounded border px-2 py-0.5 ${statusPill(r.status)}`}>
                    review: {r.status}
                  </span>
                </div>
              </div>
              <div className="text-[11px] text-slate-400">
                Submitted: {new Date(r.created_at).toLocaleString()}
              </div>
              {r.status === 'rejected' && r.rejection_reason && (
                <div className="rounded border border-rose-400/25 bg-rose-500/10 p-2 text-[11px] text-rose-100">
                  <strong>Action required (resubmit above):</strong> {r.rejection_reason}
                  <div className="mt-1 text-[10px] text-rose-200/80">
                    Replaces Doc UUID: <code className="select-all text-sky-200">{r.id}</code>
                  </div>
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

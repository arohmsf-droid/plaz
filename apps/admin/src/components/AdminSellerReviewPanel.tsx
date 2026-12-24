'use client';

import { useCallback, useEffect, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  FileText,
  History,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  XCircle,
} from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface SellerReviewRow {
  id: string;
  business_name: string;
  legal_entity_name: string | null;
  legal_entity_type: string | null;
  business_email: string;
  city: string;
  state: string;
  postal_code: string;
  pickup_postal_code: string | null;
  pan_masked: string | null;
  fssai_license_number: string | null;
  gstin: string | null;
  payout_account_last4: string | null;
  payout_ifsc: string | null;
  payout_verified: boolean;
  agreement_version: string | null;
  agreement_accepted_at: string | null;
  status: string;
  lifecycle_status: string;
  review_note: string | null;
  approved_by: string | null;
  approved_at: string | null;
  created_at: string;
}

interface SellerDocSummary {
  id: string;
  seller_id: string;
  document_type: string;
  document_scope: string;
  version: number;
  replaces_document_id: string | null;
  scan_status: string;
  status: string;
  rejection_reason: string | null;
}

interface AuditSummary {
  id: string;
  entity_id: string;
  action: string;
  created_at: string;
}

function statusBadge(status: string): string {
  if (status === 'active' || status === 'approved' || status === 'clean') {
    return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  }
  if (status === 'rejected' || status === 'suspended' || status === 'quarantined' || status === 'scan_failed') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function AdminSellerReviewPanel() {
  const [sellers, setSellers] = useState<SellerReviewRow[]>([]);
  const [docsBySeller, setDocsBySeller] = useState<Record<string, SellerDocSummary[]>>({});
  const [auditsBySeller, setAuditsBySeller] = useState<Record<string, AuditSummary[]>>({});
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [busyId, setBusyId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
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

    const { data: sellerRows, error: sErr } = await supabase
      .from('sellers')
      .select(
        'id,business_name,legal_entity_name,legal_entity_type,business_email,city,state,postal_code,pickup_postal_code,pan_masked,fssai_license_number,gstin,payout_account_last4,payout_ifsc,payout_verified,agreement_version,agreement_accepted_at,status,lifecycle_status,review_note,approved_by,approved_at,created_at',
      )
      .order('created_at', { ascending: false })
      .limit(100);

    if (sErr) {
      setError(sErr.message);
      setLoading(false);
      return;
    }

    const list = (sellerRows ?? []) as SellerReviewRow[];
    setSellers(list);

    const ids = list.map((s) => s.id);
    if (ids.length > 0) {
      const [{ data: docRows }, { data: auditRows }] = await Promise.all([
        supabase
          .from('seller_documents')
          .select('id,seller_id,document_type,document_scope,version,replaces_document_id,scan_status,status,rejection_reason')
          .in('seller_id', ids)
          .order('version', { ascending: false }),
        supabase
          .from('audit_logs')
          .select('id,entity_id,action,created_at')
          .eq('entity_table', 'sellers')
          .in('entity_id', ids)
          .order('created_at', { ascending: false })
          .limit(200),
      ]);

      const dMap: Record<string, SellerDocSummary[]> = {};
      for (const d of (docRows ?? []) as SellerDocSummary[]) {
        (dMap[d.seller_id] ??= []).push(d);
      }
      setDocsBySeller(dMap);

      const aMap: Record<string, AuditSummary[]> = {};
      for (const a of (auditRows ?? []) as AuditSummary[]) {
        (aMap[a.entity_id] ??= []).push(a);
      }
      setAuditsBySeller(aMap);
    }

    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function review(seller: SellerReviewRow, action: 'approve' | 'reject' | 'more_info' | 'suspend') {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const note = (notes[seller.id] ?? '').trim();
    if (action !== 'approve' && note.length < 5) {
      setError(`Provide a review note (min 5 characters) for "${action}".`);
      return;
    }

    setBusyId(seller.id);
    setError(null);
    setMsg(null);
    const { error: rpcErr } = await supabase.rpc('review_seller', {
      p_seller_id: seller.id,
      p_action: action,
      p_note: note || null,
    });
    setBusyId(null);

    if (rpcErr) {
      setError(rpcErr.message);
      return;
    }

    setNotes((prev) => ({ ...prev, [seller.id]: '' }));
    setMsg(`Seller "${seller.business_name}" updated via atomic review_seller (${action}).`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div>
          <h2 className="text-sm font-semibold text-white">
            Seller Onboarding Review Queue ({sellers.length})
          </h2>
          <p className="text-[11px] text-slate-400">
            Uses atomic <code className="text-sky-200">review_seller()</code> RPC with immutable{' '}
            <code className="text-sky-200">audit_logs</code>. Full PAN and bank numbers are never
            displayed.
          </p>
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
        <div className="text-slate-400">Loading seller applications...</div>
      ) : sellers.length === 0 ? (
        <div className="text-slate-400">No seller applications found.</div>
      ) : (
        <div className="space-y-4">
          {sellers.map((s) => {
            const docs = docsBySeller[s.id] ?? [];
            const audits = (auditsBySeller[s.id] ?? []).slice(0, 4);
            return (
              <div key={s.id} className="space-y-3 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <div className="text-sm font-semibold text-white">{s.business_name}</div>
                    <div className="text-[11px] text-slate-400">
                      {s.legal_entity_type ?? 'unspecified'} • {s.city}, {s.state} ({s.postal_code})
                      {s.pickup_postal_code && s.pickup_postal_code !== s.postal_code && (
                        <span> • Pickup PIN: {s.pickup_postal_code}</span>
                      )}
                    </div>
                    <div className="mt-1 flex flex-wrap gap-3 text-[11px] text-slate-300">
                      <span>PAN: {s.pan_masked ?? '—'}</span>
                      <span>FSSAI: {s.fssai_license_number ?? '—'}</span>
                      <span>GSTIN: {s.gstin ?? '—'}</span>
                      <span>Bank: {s.payout_account_last4 ? `••••${s.payout_account_last4}` : '—'} ({s.payout_ifsc ?? '—'})</span>
                      <span>Agreement: {s.agreement_version ?? 'unsigned'}</span>
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5 text-[10px]">
                    <span className={`rounded border px-2 py-0.5 ${statusBadge(s.status)}`}>
                      status: {s.status}
                    </span>
                    <span className={`rounded border px-2 py-0.5 ${statusBadge(s.lifecycle_status)}`}>
                      lifecycle: {s.lifecycle_status}
                    </span>
                  </div>
                </div>

                {s.review_note && (
                  <div className="rounded border border-white/10 bg-white/5 px-2.5 py-1.5 text-[11px] text-slate-200">
                    <strong>Latest note:</strong> {s.review_note}
                  </div>
                )}

                <div className="space-y-1.5">
                  <div className="flex items-center gap-1.5 text-[11px] font-medium text-slate-300">
                    <FileText className="h-3.5 w-3.5 text-sky-400" />
                    <span>Linked KYC &amp; Compliance Documents ({docs.length})</span>
                  </div>
                  {docs.length === 0 ? (
                    <div className="text-[11px] text-amber-200/90">No KYC documents uploaded yet.</div>
                  ) : (
                    <div className="grid gap-1.5 sm:grid-cols-2">
                      {docs.map((d) => (
                        <div
                          key={d.id}
                          className="flex items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-900/60 px-2.5 py-1.5 text-[11px]"
                        >
                          <div className="min-w-0 truncate">
                            <span className="font-medium text-white">{d.document_type}</span>{' '}
                            <span className="text-slate-400">v{d.version}</span>
                            {d.replaces_document_id && (
                              <span className="ml-1 text-[10px] text-sky-300">(resubmission)</span>
                            )}
                          </div>
                          <div className="flex shrink-0 gap-1 text-[10px]">
                            <span className={`inline-flex items-center gap-0.5 rounded border px-1.5 py-0.5 ${statusBadge(d.scan_status)}`}>
                              {d.scan_status === 'clean' ? <ShieldCheck className="h-2.5 w-2.5" /> : <ShieldAlert className="h-2.5 w-2.5" />}
                              {d.scan_status}
                            </span>
                            <span className={`rounded border px-1.5 py-0.5 ${statusBadge(d.status)}`}>
                              {d.status}
                            </span>
                          </div>
                        </div>
                      ))}
                    </div>
                  )}
                </div>

                {audits.length > 0 && (
                  <div className="flex flex-wrap items-center gap-2 text-[10px] text-slate-400">
                    <History className="h-3 w-3" />
                    {audits.map((a) => (
                      <span key={a.id} className="rounded bg-white/5 px-1.5 py-0.5">
                        {a.action} ({new Date(a.created_at).toLocaleDateString()})
                      </span>
                    ))}
                  </div>
                )}

                <div className="flex flex-col gap-2 sm:flex-row">
                  <input
                    placeholder="Decision note (min 5 chars required for reject, more_info, suspend)"
                    value={notes[s.id] ?? ''}
                    onChange={(e) => setNotes((prev) => ({ ...prev, [s.id]: e.target.value }))}
                    className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                  />
                  <div className="flex flex-wrap gap-1.5">
                    <button
                      type="button"
                      disabled={busyId === s.id}
                      onClick={() => void review(s, 'approve')}
                      className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                    >
                      <CheckCircle2 className="h-3.5 w-3.5" /> Approve
                    </button>
                    <button
                      type="button"
                      disabled={busyId === s.id}
                      onClick={() => void review(s, 'more_info')}
                      className="inline-flex items-center gap-1 rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                    >
                      <AlertTriangle className="h-3.5 w-3.5" /> More Info
                    </button>
                    <button
                      type="button"
                      disabled={busyId === s.id}
                      onClick={() => void review(s, 'reject')}
                      className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                    >
                      <XCircle className="h-3.5 w-3.5" /> Reject
                    </button>
                    <button
                      type="button"
                      disabled={busyId === s.id}
                      onClick={() => void review(s, 'suspend')}
                      className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
                    >
                      Suspend
                    </button>
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

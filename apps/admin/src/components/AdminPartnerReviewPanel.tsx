'use client';

import { useCallback, useEffect, useRef, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  ExternalLink,
  FileText,
  History,
  RefreshCw,
  ShieldAlert,
  ShieldCheck,
  Truck,
  XCircle,
} from 'lucide-react';
import {
  createBrowserSupabaseClient,
  createIdempotencyKeyManager,
  fetchPartnerDocuments,
  getMissingPartnerDocs,
  isSupabaseConfigured,
  requestSignedMediaUrl,
  reviewDeliveryPartner,
  reviewPartnerDocument,
  type PartnerDocumentRow,
  type PartnerReviewAction,
  type PartnerType,
} from '@plaz/api';

interface PartnerRow {
  id: string;
  partner_code: string;
  partner_type: PartnerType | null;
  business_name: string | null;
  home_hub_id: string | null;
  vehicle_type: string;
  vehicle_registration: string | null;
  has_cold_box: boolean;
  capacity_kg: number | null;
  operating_postal_codes: string[] | null;
  driving_licence_masked: string | null;
  status: string;
  is_available: boolean;
  review_note: string | null;
  approved_at: string | null;
  created_at: string;
}

interface HubOption {
  id: string;
  code: string;
  name: string;
}

interface AuditEntry {
  id: string;
  entity_id: string;
  action: string;
  created_at: string;
}

function statusPill(status: string): string {
  if (status === 'active' || status === 'approved' || status === 'clean') {
    return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  }
  if (status === 'rejected' || status === 'suspended' || status === 'quarantined' || status === 'scan_failed') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function AdminPartnerReviewPanel() {
  const [partners, setPartners] = useState<PartnerRow[]>([]);
  const [docsByPartner, setDocsByPartner] = useState<Record<string, PartnerDocumentRow[]>>({});
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [auditsByPartner, setAuditsByPartner] = useState<Record<string, AuditEntry[]>>({});
  const [noteById, setNoteById] = useState<Record<string, string>>({});
  const [docNoteById, setDocNoteById] = useState<Record<string, string>>({});
  const [hubById, setHubById] = useState<Record<string, string>>({});
  const [busyId, setBusyId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const idempotencyKeysRef = useRef(createIdempotencyKeyManager());

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);

    const [{ data: dpRows, error: dpErr }, { data: hubRows }] = await Promise.all([
      supabase
        .from('delivery_partners')
        .select(
          'id,partner_code,partner_type,business_name,home_hub_id,vehicle_type,vehicle_registration,has_cold_box,capacity_kg,operating_postal_codes,driving_licence_masked,status,is_available,review_note,approved_at,created_at',
        )
        .order('created_at', { ascending: false })
        .limit(100),
      supabase.from('collection_hubs').select('id,code,name').eq('is_active', true).order('code'),
    ]);

    if (dpErr) {
      setError(dpErr.message);
      setLoading(false);
      return;
    }
    const list = (dpRows ?? []) as PartnerRow[];
    setPartners(list);
    setHubs((hubRows ?? []) as HubOption[]);

    const hMap: Record<string, string> = {};
    for (const p of list) if (p.home_hub_id) hMap[p.id] = p.home_hub_id;
    setHubById(hMap);

    const ids = list.map((p) => p.id);
    if (ids.length > 0) {
      const [docRes, { data: aRows }] = await Promise.all([
        fetchPartnerDocuments(supabase, ids),
        supabase
          .from('audit_logs')
          .select('id,entity_id,action,created_at')
          .eq('entity_table', 'delivery_partners')
          .in('entity_id', ids)
          .order('created_at', { ascending: false })
          .limit(200),
      ]);
      const dMap: Record<string, PartnerDocumentRow[]> = {};
      for (const d of docRes.data ?? []) (dMap[d.partner_id] ??= []).push(d);
      setDocsByPartner(dMap);

      const aMap: Record<string, AuditEntry[]> = {};
      for (const a of (aRows ?? []) as AuditEntry[]) (aMap[a.entity_id] ??= []).push(a);
      setAuditsByPartner(aMap);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function act(p: PartnerRow, action: PartnerReviewAction) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const note = (noteById[p.id] ?? '').trim();
    const hubId = hubById[p.id] || '';
    const attemptSig = `review_delivery_partner:${p.id}:${action}:${note}:${hubId}`;
    const idempotencyKey = idempotencyKeysRef.current.getOrCreate(attemptSig);
    setBusyId(p.id);
    setError(null);
    setMsg(null);
    const res = await reviewDeliveryPartner(supabase, {
      partnerId: p.id,
      action,
      note: note || undefined,
      homeHubId: hubId || undefined,
      idempotencyKey,
    });
    setBusyId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    idempotencyKeysRef.current.complete(attemptSig);
    setNoteById((prev) => ({ ...prev, [p.id]: '' }));
    const replaySuffix = res.data?.replayed ? ' (replayed — no duplicate created)' : '';
    setMsg(`Partner ${p.partner_code} updated via review_delivery_partner (${action})${replaySuffix}.`);
    await load();
  }

  async function actDoc(doc: PartnerDocumentRow, action: 'approve' | 'reject' | 'more_info') {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const note = (docNoteById[doc.id] ?? '').trim();
    if ((action === 'reject' || action === 'more_info') && note.length < 5) {
      setError(`Provide a clear note (min 5 characters) for ${action}.`);
      return;
    }
    const attemptSig = `review_partner_document:${doc.id}:${action}:${note}`;
    const idempotencyKey = idempotencyKeysRef.current.getOrCreate(attemptSig);
    setBusyId(doc.id);
    setError(null);
    setMsg(null);
    const res = await reviewPartnerDocument(supabase, {
      documentId: doc.id,
      action,
      note: note || undefined,
      idempotencyKey,
    });
    setBusyId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    idempotencyKeysRef.current.complete(attemptSig);
    setDocNoteById((prev) => ({ ...prev, [doc.id]: '' }));
    const replaySuffix = res.data?.replayed ? ' (replayed — no duplicate created)' : '';
    setMsg(`Document ${doc.document_type} v${doc.version} marked ${action}${replaySuffix}.`);
    await load();
  }

  async function previewDoc(doc: PartnerDocumentRow) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setError(null);
    const res = await requestSignedMediaUrl({
      supabase,
      targetType: 'partner_document',
      targetId: doc.id,
      download: false,
    });
    if (!res.url) {
      setError(res.error ?? 'Signed URL unavailable.');
      return;
    }
    window.open(res.url, '_blank', 'noopener,noreferrer');
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Truck className="h-4 w-4 text-sky-400" />
          <div>
            <h2 className="text-sm font-semibold text-white">
              Delivery Partner Verification &amp; KYC Queue ({partners.length})
            </h2>
            <p className="text-[11px] text-slate-400">
              DB-enforced KYC gates require clean + approved documents and home hub before approval.
            </p>
          </div>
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
        <div className="text-slate-400">Loading delivery partners...</div>
      ) : partners.length === 0 ? (
        <div className="text-slate-400">No delivery partners registered yet.</div>
      ) : (
        <div className="space-y-4">
          {partners.map((p) => {
            const docs = docsByPartner[p.id] ?? [];
            const ptype = p.partner_type ?? 'individual';
            const missing = getMissingPartnerDocs(ptype, docs);
            const audits = (auditsByPartner[p.id] ?? []).slice(0, 4);
            return (
              <div key={p.id} className="space-y-3 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <div className="text-sm font-semibold text-white">
                      {p.partner_code}
                      {p.business_name && <span className="font-normal text-slate-300"> · {p.business_name}</span>}
                    </div>
                    <div className="text-[11px] text-slate-400">
                      {ptype} · {p.vehicle_type}
                      {p.vehicle_registration ? ` (${p.vehicle_registration})` : ''}
                      {p.has_cold_box ? ' · Cold-box' : ''}
                      {p.capacity_kg ? ` · ${p.capacity_kg} kg` : ''}
                      {p.driving_licence_masked ? ` · DL: ${p.driving_licence_masked}` : ''}
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5 text-[10px]">
                    <span className={`rounded border px-2 py-0.5 ${statusPill(p.status)}`}>{p.status}</span>
                    <span className={`rounded border px-2 py-0.5 ${p.is_available ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200' : 'border-white/15 bg-white/5 text-slate-300'}`}>
                      {p.is_available ? 'Online' : 'Offline'}
                    </span>
                  </div>
                </div>

                {missing.length > 0 && p.status !== 'active' && (
                  <div className="rounded border border-amber-400/25 bg-amber-500/10 px-2.5 py-1.5 text-[11px] text-amber-100">
                    Missing mandatory approved+clean docs: {missing.join(', ')}
                  </div>
                )}

                <div className="space-y-1.5">
                  <div className="flex items-center gap-1.5 text-[11px] font-medium text-slate-300">
                    <FileText className="h-3.5 w-3.5 text-sky-400" />
                    <span>Partner KYC Documents ({docs.length})</span>
                  </div>
                  {docs.length === 0 ? (
                    <div className="text-[11px] text-slate-400">No documents uploaded yet.</div>
                  ) : (
                    <div className="space-y-1.5">
                      {docs.map((d) => (
                        <div key={d.id} className="space-y-1.5 rounded border border-white/10 bg-plaz-navy-900/60 p-2.5 text-[11px]">
                          <div className="flex flex-wrap items-center justify-between gap-2">
                            <span>
                              <strong className="text-white">{d.document_type}</strong> v{d.version}
                              {d.replaces_document_id && <span className="ml-1 text-[10px] text-sky-300">(resubmission)</span>}
                            </span>
                            <div className="flex items-center gap-1.5 text-[10px]">
                              <span className={`inline-flex items-center gap-0.5 rounded border px-1.5 py-0.5 ${statusPill(d.scan_status)}`}>
                                {d.scan_status === 'clean' ? <ShieldCheck className="h-2.5 w-2.5" /> : <ShieldAlert className="h-2.5 w-2.5" />}
                                {d.scan_status}
                              </span>
                              <span className={`rounded border px-1.5 py-0.5 ${statusPill(d.status)}`}>{d.status}</span>
                              <button
                                type="button"
                                disabled={d.scan_status !== 'clean'}
                                onClick={() => void previewDoc(d)}
                                className="inline-flex items-center gap-0.5 rounded border border-white/15 px-1.5 py-0.5 text-sky-200 hover:bg-white/10 disabled:opacity-40"
                              >
                                <ExternalLink className="h-2.5 w-2.5" /> View
                              </button>
                            </div>
                          </div>
                          {d.status !== 'approved' && (
                            <div className="flex gap-1.5">
                              <input
                                placeholder="Reason / note (min 5 chars for reject or more info)"
                                value={docNoteById[d.id] ?? ''}
                                onChange={(e) => setDocNoteById((prev) => ({ ...prev, [d.id]: e.target.value }))}
                                className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                              />
                              <button
                                type="button"
                                disabled={busyId === d.id || d.scan_status !== 'clean'}
                                onClick={() => void actDoc(d, 'approve')}
                                className="rounded bg-emerald-600 px-2 py-1 text-white hover:bg-emerald-500 disabled:opacity-40"
                              >
                                {busyId === d.id ? 'Working...' : 'Approve'}
                              </button>
                              <button
                                type="button"
                                disabled={busyId === d.id}
                                onClick={() => void actDoc(d, 'more_info')}
                                className="rounded border border-amber-400/30 bg-amber-500/15 px-2 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                              >
                                More Info
                              </button>
                              <button
                                type="button"
                                disabled={busyId === d.id}
                                onClick={() => void actDoc(d, 'reject')}
                                className="rounded border border-rose-400/30 bg-rose-500/15 px-2 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                              >
                                Reject
                              </button>
                            </div>
                          )}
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
                  <select
                    value={hubById[p.id] ?? ''}
                    onChange={(e) => setHubById((prev) => ({ ...prev, [p.id]: e.target.value }))}
                    className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1.5 text-white"
                  >
                    <option value="">Home hub (required to approve)</option>
                    {hubs.map((h) => (
                      <option key={h.id} value={h.id}>
                        {h.code} — {h.name}
                      </option>
                    ))}
                  </select>
                  <input
                    placeholder="Decision note (min 5 chars for reject/more_info/suspend)"
                    value={noteById[p.id] ?? ''}
                    onChange={(e) => setNoteById((prev) => ({ ...prev, [p.id]: e.target.value }))}
                    className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                  />
                  <div className="flex flex-wrap gap-1.5">
                    {p.status !== 'active' && (
                      <button
                        type="button"
                        disabled={busyId === p.id || (p.status !== 'suspended' && (missing.length > 0 || !hubById[p.id]))}
                        onClick={() => void act(p, p.status === 'suspended' ? 'reactivate' : 'approve')}
                        className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-40"
                      >
                        <CheckCircle2 className="h-3.5 w-3.5" /> {p.status === 'suspended' ? 'Reactivate' : 'Approve'}
                      </button>
                    )}
                    <button
                      type="button"
                      disabled={busyId === p.id}
                      onClick={() => void act(p, 'more_info')}
                      className="inline-flex items-center gap-1 rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                    >
                      <AlertTriangle className="h-3.5 w-3.5" /> More Info
                    </button>
                    <button
                      type="button"
                      disabled={busyId === p.id}
                      onClick={() => void act(p, 'reject')}
                      className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                    >
                      <XCircle className="h-3.5 w-3.5" /> Reject
                    </button>
                    {p.status === 'active' && (
                      <button
                        type="button"
                        disabled={busyId === p.id}
                        onClick={() => void act(p, 'suspend')}
                        className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
                      >
                        Suspend
                      </button>
                    )}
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

'use client';

import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { ExternalLink, FileUp, RefreshCw, ShieldAlert, ShieldCheck } from 'lucide-react';
import { validateFileSizeAndType } from '@plaz/validation';
import {
  createBrowserSupabaseClient,
  fetchPartnerDocuments,
  getMissingPartnerDocs,
  isSupabaseConfigured,
  maskDrivingLicence,
  PARTNER_MANDATORY_DOCS,
  requestSignedMediaUrl,
  uploadMediaWithRetry,
  type PartnerDocScope,
  type PartnerDocType,
  type PartnerDocumentRow,
  type PartnerType,
} from '@plaz/api';

const DOC_LABELS: Record<PartnerDocType, { label: string; scope: PartnerDocScope }> = {
  identity_proof: { label: 'Identity Proof', scope: 'identity' },
  driving_licence: { label: 'Driving Licence', scope: 'identity' },
  vehicle_rc: { label: 'Vehicle RC', scope: 'vehicle' },
  vehicle_insurance: { label: 'Vehicle Insurance', scope: 'vehicle' },
  address_proof: { label: 'Address Proof', scope: 'address' },
  profile_photo: { label: 'Profile Photo', scope: 'profile' },
  business_registration: { label: 'Business Registration', scope: 'business' },
  pan_proof: { label: 'PAN Proof', scope: 'business' },
  gst_certificate: { label: 'GST Certificate', scope: 'business' },
  authorised_rep_id: { label: 'Authorised Representative ID', scope: 'identity' },
  business_address_proof: { label: 'Business Address Proof', scope: 'address' },
};

function badgeClass(status: string): string {
  if (status === 'approved' || status === 'clean') return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  if (status === 'rejected' || status === 'quarantined' || status === 'scan_failed') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function PartnerKycPanel({ refreshKey = 0 }: { refreshKey?: number }) {
  const [partnerId, setPartnerId] = useState<string | null>(null);
  const [partnerType, setPartnerType] = useState<PartnerType>('individual');
  const [docs, setDocs] = useState<PartnerDocumentRow[]>([]);
  const [docType, setDocType] = useState<PartnerDocType>('identity_proof');
  const [docNumber, setDocNumber] = useState('');
  const [replacesDoc, setReplacesDoc] = useState<PartnerDocumentRow | null>(null);
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [previewingId, setPreviewingId] = useState<string | null>(null);
  const [progress, setProgress] = useState(0);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);
  const loadReqIdRef = useRef(0);

  const clearUploadDraft = useCallback(() => {
    setFile(null);
    setDocNumber('');
    if (fileInputRef.current) fileInputRef.current.value = '';
  }, []);

  const load = useCallback(async () => {
    const reqId = ++loadReqIdRef.current;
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
    const { data: userData, error: userErr } = await supabase.auth.getUser();
    if (reqId !== loadReqIdRef.current) return;
    if (userErr || !userData.user) {
      setPartnerId(null);
      setDocs([]);
      setReplacesDoc(null);
      setLoading(false);
      return;
    }
    const { data: dp, error: dpErr } = await supabase
      .from('delivery_partners')
      .select('id,partner_type')
      .eq('user_id', userData.user.id)
      .maybeSingle();
    if (reqId !== loadReqIdRef.current) return;
    if (dpErr) {
      setError(dpErr.message);
      setLoading(false);
      return;
    }
    if (!dp?.id) {
      setPartnerId(null);
      setDocs([]);
      setReplacesDoc(null);
      setLoading(false);
      return;
    }
    setPartnerId(dp.id as string);
    setPartnerType(((dp.partner_type as PartnerType | null) ?? 'individual'));
    const dRes = await fetchPartnerDocuments(supabase, [dp.id as string]);
    if (reqId !== loadReqIdRef.current) return;
    if (dRes.error) setError(dRes.error);
    else setDocs(dRes.data ?? []);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
    return () => {
      loadReqIdRef.current += 1;
    };
  }, [load, refreshKey]);

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((event) => {
      if (event === 'SIGNED_OUT') {
        loadReqIdRef.current += 1;
        setPartnerId(null);
        setDocs([]);
        setReplacesDoc(null);
        clearUploadDraft();
        setError(null);
        setMsg(null);
        setLoading(false);
      } else if (event === 'SIGNED_IN' || event === 'USER_UPDATED') {
        void load();
      }
    });
    return () => {
      subscription.unsubscribe();
    };
  }, [load, clearUploadDraft]);

  async function onUpload(e: FormEvent) {
    e.preventDefault();
    if (busy) return;
    if (!partnerId || !file) {
      setError('Select a valid PDF/JPEG/PNG/WebP document first.');
      return;
    }
    const check = validateFileSizeAndType({
      fileName: file.name,
      mimeType: file.type,
      sizeBytes: file.size,
      maxBytes: 15 * 1024 * 1024,
      allowPdf: docType !== 'profile_photo',
    });
    if (!check.ok) {
      setError(check.error);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const docId = crypto.randomUUID();
    const path = `${partnerId}/originals/partner_docs/${docId}.${check.ext}`;
    const maskedNo = docNumber.trim() ? maskDrivingLicence(docNumber.trim()) : null;

    setBusy(true);
    setError(null);
    setMsg(null);
    setProgress(0);

    const res = await uploadMediaWithRetry({
      supabase,
      bucket: 'verification-documents',
      path,
      file,
      contentType: file.type,
      onProgress: setProgress,
      commitMetadata: async (checksumHex) =>
        await supabase.from('partner_documents').insert({
          id: docId,
          partner_id: partnerId,
          bucket_name: 'verification-documents',
          document_scope: DOC_LABELS[docType].scope,
          document_type: docType,
          document_number_masked: maskedNo,
          storage_path: path,
          mime_type: file.type,
          file_size_bytes: file.size,
          sha256_checksum: checksumHex,
          replaces_document_id: replacesDoc?.id ?? null,
          status: 'pending',
        }),
    });
    setBusy(false);
    if (!res.ok) {
      setError(res.error ?? 'Upload failed.');
      return;
    }
    clearUploadDraft();
    setReplacesDoc(null);
    setMsg(`Uploaded securely to private storage. Malware scan status: ${res.scanStatus}.`);
    await load();
  }

  async function onPreview(doc: PartnerDocumentRow) {
    if (doc.scan_status !== 'clean' || previewingId) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setPreviewingId(doc.id);
    setError(null);
    const res = await requestSignedMediaUrl({
      supabase,
      targetType: 'partner_document',
      targetId: doc.id,
      download: false,
    });
    setPreviewingId(null);
    if (!res.url) {
      setError(res.error ?? 'Unable to generate secure preview URL.');
      return;
    }
    window.open(res.url, '_blank', 'noopener,noreferrer');
  }

  if (loading) return <div className="plaz-panel p-4 text-xs text-slate-400">Loading KYC checklist...</div>;
  if (!partnerId) return null;

  const mandatory = PARTNER_MANDATORY_DOCS[partnerType];
  const missing = getMissingPartnerDocs(partnerType, docs);

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <FileUp className="h-4 w-4 text-emerald-400" />
          <span>Partner KYC Documents ({partnerType})</span>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      <div className="flex flex-wrap gap-1.5 text-[10px]">
        {mandatory.map((m) => {
          const isMissing = missing.includes(m);
          return (
            <span
              key={m}
              className={`rounded border px-2 py-0.5 ${
                isMissing
                  ? 'border-amber-400/30 bg-amber-500/15 text-amber-200'
                  : 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200'
              }`}
            >
              {isMissing ? 'Pending: ' : 'Approved: '}
              {DOC_LABELS[m].label}
            </span>
          );
        })}
      </div>

      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}

      <form onSubmit={onUpload} className="grid gap-2.5 sm:grid-cols-2">
        {replacesDoc && (
          <div className="flex flex-wrap items-center justify-between gap-2 rounded border border-amber-400/35 bg-amber-500/10 px-3 py-2 text-[11px] text-amber-100 sm:col-span-2">
            <span>
              Replacing <strong>{DOC_LABELS[replacesDoc.document_type]?.label ?? replacesDoc.document_type}</strong> (v{replacesDoc.version}). New upload will be saved as v{replacesDoc.version + 1}.
            </span>
            <button
              type="button"
              onClick={() => {
                setReplacesDoc(null);
                clearUploadDraft();
              }}
              className="rounded border border-amber-300/40 px-2 py-0.5 text-[10px] hover:bg-amber-500/20"
            >
              Cancel
            </button>
          </div>
        )}
        <select
          value={docType}
          disabled={Boolean(replacesDoc)}
          onChange={(e) => setDocType(e.target.value as PartnerDocType)}
          className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white disabled:opacity-60"
        >
          {Object.entries(DOC_LABELS).map(([k, v]) => (
            <option key={k} value={k}>
              {v.label} ({v.scope})
            </option>
          ))}
        </select>
        <input
          placeholder="Doc number (stored masked, optional)"
          value={docNumber}
          onChange={(e) => setDocNumber(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
        />
        <input
          ref={fileInputRef}
          type="file"
          accept={docType === 'profile_photo' ? 'image/jpeg,image/png,image/webp' : '.pdf,image/jpeg,image/png,image/webp'}
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
          className="text-slate-300 sm:col-span-2"
        />
        <div className="sm:col-span-2">
          <button
            type="submit"
            disabled={busy}
            className="rounded bg-emerald-600 px-4 py-2 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
          >
            {busy ? `Uploading ${progress}%...` : replacesDoc ? 'Upload Replacement & Queue Scan' : 'Upload & Queue ClamAV Scan'}
          </button>
        </div>
      </form>

      {docs.length > 0 && (() => {
        const replacedIds = new Set(
          docs.map((x) => x.replaces_document_id).filter((id): id is string => Boolean(id)),
        );
        return (
          <div className="space-y-2 border-t border-white/10 pt-3">
            {docs.map((d) => {
              const isSuperseded =
                replacedIds.has(d.id) ||
                docs.some(
                  (other) =>
                    other.id !== d.id &&
                    other.document_type === d.document_type &&
                    other.version > d.version,
                );
              const isScanBlocked =
                d.scan_status === 'quarantined' || d.scan_status === 'scan_failed';
              const needsReplacement =
                !isSuperseded &&
                (d.status === 'rejected' || d.status === 'under_review' || isScanBlocked);
              return (
                <div key={d.id} className="space-y-1 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <span>
                      <strong className="text-white">{DOC_LABELS[d.document_type]?.label ?? d.document_type}</strong>{' '}
                      <span className="text-slate-400">v{d.version}</span>
                      {d.document_number_masked && (
                        <span className="ml-2 text-slate-400">{d.document_number_masked}</span>
                      )}
                    </span>
                    <div className="flex flex-wrap items-center gap-1.5 text-[10px]">
                      {d.scan_status === 'clean' && (
                        <button
                          type="button"
                          disabled={previewingId === d.id}
                          onClick={() => void onPreview(d)}
                          className="inline-flex items-center gap-1 rounded border border-sky-400/30 bg-sky-500/15 px-1.5 py-0.5 text-sky-100 hover:bg-sky-500/25 disabled:opacity-50"
                        >
                          <ExternalLink className="h-3 w-3" />
                          {previewingId === d.id ? 'Opening...' : 'Preview'}
                        </button>
                      )}
                      <span className={`inline-flex items-center gap-1 rounded border px-1.5 py-0.5 ${badgeClass(d.scan_status)}`}>
                        {d.scan_status === 'clean' ? <ShieldCheck className="h-3 w-3" /> : <ShieldAlert className="h-3 w-3" />}
                        scan: {d.scan_status}
                      </span>
                      <span className={`rounded border px-1.5 py-0.5 ${badgeClass(d.status)}`}>
                        {d.status}
                      </span>
                    </div>
                  </div>
                  {(d.status === 'rejected' || d.status === 'under_review' || isScanBlocked) && (
                    <div className="flex flex-wrap items-center justify-between gap-2 text-[11px] text-rose-200">
                      <span>
                        {d.status === 'rejected'
                          ? d.rejection_reason
                            ? `Rejected: ${d.rejection_reason}`
                            : 'Rejected — replacement required.'
                          : d.status === 'under_review'
                            ? d.rejection_reason
                              ? `More info requested: ${d.rejection_reason}`
                              : 'More information requested by reviewer.'
                            : d.scan_status === 'quarantined'
                              ? 'Quarantined by malware scan — upload a clean replacement.'
                              : 'Malware scan failed — upload a clean replacement or retry later.'}
                      </span>
                      {needsReplacement ? (
                        <button
                          type="button"
                          onClick={() => {
                            clearUploadDraft();
                            setDocType(d.document_type);
                            setReplacesDoc(d);
                            setError(null);
                            setMsg(null);
                          }}
                          className="rounded border border-amber-400/35 bg-amber-500/15 px-2.5 py-1 text-[10px] font-semibold text-amber-100 hover:bg-amber-500/25"
                        >
                          Replace Document
                        </button>
                      ) : isSuperseded ? (
                        <span className="rounded border border-white/10 bg-white/5 px-2 py-0.5 text-[10px] text-slate-400">
                          Superseded
                        </span>
                      ) : null}
                    </div>
                  )}
                </div>
              );
            })}
          </div>
        );
      })()}
    </div>
  );
}

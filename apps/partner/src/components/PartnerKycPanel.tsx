'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { FileUp, RefreshCw, ShieldAlert, ShieldCheck } from 'lucide-react';
import { validateFileSizeAndType } from '@plaz/validation';
import {
  createBrowserSupabaseClient,
  fetchPartnerDocuments,
  getMissingPartnerDocs,
  isSupabaseConfigured,
  PARTNER_MANDATORY_DOCS,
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

export function PartnerKycPanel() {
  const [partnerId, setPartnerId] = useState<string | null>(null);
  const [partnerType, setPartnerType] = useState<PartnerType>('individual');
  const [docs, setDocs] = useState<PartnerDocumentRow[]>([]);
  const [docType, setDocType] = useState<PartnerDocType>('identity_proof');
  const [docNumber, setDocNumber] = useState('');
  const [replacesId, setReplacesId] = useState('');
  const [file, setFile] = useState<File | null>(null);
  const [busy, setBusy] = useState(false);
  const [progress, setProgress] = useState(0);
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
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) {
      setLoading(false);
      return;
    }
    const { data: dp, error: dpErr } = await supabase
      .from('delivery_partners')
      .select('id,partner_type')
      .eq('user_id', userData.user.id)
      .maybeSingle();
    if (dpErr) {
      setError(dpErr.message);
      setLoading(false);
      return;
    }
    if (!dp?.id) {
      setPartnerId(null);
      setLoading(false);
      return;
    }
    setPartnerId(dp.id as string);
    setPartnerType(((dp.partner_type as PartnerType | null) ?? 'individual'));
    const dRes = await fetchPartnerDocuments(supabase, [dp.id as string]);
    if (dRes.error) setError(dRes.error);
    else setDocs(dRes.data ?? []);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function onUpload(e: FormEvent) {
    e.preventDefault();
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
    const maskedNo = docNumber.trim()
      ? `${'•'.repeat(Math.max(0, docNumber.trim().length - 4))}${docNumber.trim().slice(-4)}`
      : null;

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
          replaces_document_id: replacesId.trim() || null,
          status: 'pending',
        }),
    });
    setBusy(false);
    if (!res.ok) {
      setError(res.error ?? 'Upload failed.');
      return;
    }
    setFile(null);
    setDocNumber('');
    setReplacesId('');
    setMsg(`Uploaded securely to private storage. Malware scan status: ${res.scanStatus}.`);
    await load();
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
        <select
          value={docType}
          onChange={(e) => setDocType(e.target.value as PartnerDocType)}
          className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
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
          placeholder="Replaces Rejected Doc UUID (optional)"
          value={replacesId}
          onChange={(e) => setReplacesId(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
        />
        <input
          type="file"
          accept={docType === 'profile_photo' ? 'image/jpeg,image/png,image/webp' : '.pdf,image/jpeg,image/png,image/webp'}
          onChange={(e) => setFile(e.target.files?.[0] ?? null)}
          className="text-slate-300"
        />
        <div className="sm:col-span-2">
          <button
            type="submit"
            disabled={busy}
            className="rounded bg-emerald-600 px-4 py-2 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
          >
            {busy ? `Uploading ${progress}%...` : 'Upload & Queue ClamAV Scan'}
          </button>
        </div>
      </form>

      {docs.length > 0 && (
        <div className="space-y-2 border-t border-white/10 pt-3">
          {docs.map((d) => (
            <div key={d.id} className="space-y-1 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <span>
                  <strong className="text-white">{DOC_LABELS[d.document_type]?.label ?? d.document_type}</strong>{' '}
                  <span className="text-slate-400">v{d.version}</span>
                  {d.document_number_masked && (
                    <span className="ml-2 text-slate-400">{d.document_number_masked}</span>
                  )}
                </span>
                <div className="flex gap-1.5 text-[10px]">
                  <span className={`inline-flex items-center gap-1 rounded border px-1.5 py-0.5 ${badgeClass(d.scan_status)}`}>
                    {d.scan_status === 'clean' ? <ShieldCheck className="h-3 w-3" /> : <ShieldAlert className="h-3 w-3" />}
                    scan: {d.scan_status}
                  </span>
                  <span className={`rounded border px-1.5 py-0.5 ${badgeClass(d.status)}`}>
                    {d.status}
                  </span>
                </div>
              </div>
              {d.status === 'rejected' && d.rejection_reason && (
                <div className="text-[11px] text-rose-200">
                  Rejected: {d.rejection_reason} — Replaces UUID:{' '}
                  <code className="select-all text-sky-200">{d.id}</code>
                </div>
              )}
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

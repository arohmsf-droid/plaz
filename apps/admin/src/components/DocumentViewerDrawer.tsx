'use client';

import { useState } from 'react';
import {
  CheckCircle2,
  Download,
  Eye,
  Lock,
  ShieldAlert,
  ShieldCheck,
  Upload,
} from 'lucide-react';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  requestSignedMediaUrl,
} from '@plaz/api';

interface DocumentViewerPanelProps {
  defaultTargetType:
    | 'seller_document'
    | 'lab_report'
    | 'seller_media'
    | 'order_evidence'
    | 'customer_disclosure'
    | 'product_staging';
}

export function DocumentViewerPanel({ defaultTargetType }: DocumentViewerPanelProps) {
  const [targetType, setTargetType] = useState(defaultTargetType);
  const [targetId, setTargetId] = useState('');
  const [reason, setReason] = useState('');
  const [orderRef, setOrderRef] = useState('');
  const [signedUrl, setSignedUrl] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function handleView(download = false) {
    if (!targetId.trim()) return setMsg('Enter a record UUID to preview.');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return setMsg('Supabase Cloud not connected yet.');
    setBusy(true);
    setMsg(null);
    const res = await requestSignedMediaUrl({
      supabase,
      targetType,
      targetId: targetId.trim(),
      download,
    });
    setBusy(false);
    if (!res.url) {
      setSignedUrl(null);
      setMsg(`Blocked / Error: ${res.error}`);
      return;
    }
    setSignedUrl(res.url);
    setMsg(`Signed URL issued (TTL ${res.expiresInSeconds}s). Access audited in audit_logs.`);
  }

  async function handlePromoteProductImage() {
    if (!targetId.trim()) return setMsg('Enter product_images UUID.');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return setMsg('Supabase Cloud not connected yet.');
    setBusy(true);
    const { data, error } = await supabase.functions.invoke('media-promote-public', {
      body: { productImageId: targetId.trim() },
    });
    setBusy(false);
    setMsg(error ? error.message : `Promoted to public product-images: ${data?.publishedPath}`);
  }

  async function handleDisclosureAction(action: 'publish' | 'revoke') {
    if (!targetId.trim()) return setMsg('Enter customer_disclosures UUID.');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return setMsg('Supabase Cloud not connected yet.');
    setBusy(true);
    const { data, error } = await supabase.functions.invoke('media-publish-disclosure', {
      body: { disclosureId: targetId.trim(), action, reason: reason.trim() || undefined },
    });
    setBusy(false);
    setMsg(error ? error.message : `Disclosure ${action} completed: ${JSON.stringify(data)}`);
  }

  async function handleLegalAction(mode: 'restrict' | 'restore' | 'erase') {
    if (!targetId.trim() || reason.trim().length < 10) {
      return setMsg('Provide record UUID and a documented legal reason (min 10 chars).');
    }
    const tableMap: Record<string, string> = {
      seller_document: 'seller_documents',
      lab_report: 'lab_reports',
      seller_media: 'seller_media',
      customer_disclosure: 'customer_disclosures',
    };
    const table = tableMap[targetType];
    if (!table) return setMsg('Legal RPC supports seller_document, lab_report, seller_media, or customer_disclosure.');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return setMsg('Supabase Cloud not connected yet.');
    setBusy(true);
    const rpcName =
      mode === 'restrict'
        ? 'legal_restrict_evidence'
        : mode === 'restore'
          ? 'legal_restore_evidence'
          : 'legal_erase_evidence_pii';
    const args =
      mode === 'restrict'
        ? { p_table: table, p_id: targetId.trim(), p_reason: reason.trim(), p_order_ref: orderRef.trim() || null }
        : mode === 'restore'
          ? { p_table: table, p_id: targetId.trim(), p_reason: reason.trim() }
          : { p_table: table, p_id: targetId.trim(), p_order_ref: orderRef.trim(), p_reason: reason.trim() };
    const { data, error } = await supabase.rpc(rpcName, args);
    setBusy(false);
    setMsg(error ? error.message : `${rpcName}: ${JSON.stringify(data)}`);
  }

  return (
    <div className="plaz-panel space-y-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <ShieldCheck className="h-4 w-4 text-sky-400" />
          <span>Secure Document &amp; Media Review Console</span>
        </div>
        <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
          {isSupabaseConfigured() ? 'Edge-Function Signed URLs' : 'Supabase Ready'}
        </span>
      </div>

      <p className="text-xs text-slate-400">
        All private views require <code className="text-slate-300">scan_status = &apos;clean&apos;</code>{' '}
        and write an immutable <code className="text-slate-300">audit_logs</code> entry. Identity
        docs use 2-minute TTL; verification &amp; disclosure copies use 5-minute TTL.
      </p>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        <label className="text-xs text-slate-300">
          <span className="text-slate-400">Target Type</span>
          <select
            value={targetType}
            onChange={(e) => setTargetType(e.target.value as typeof targetType)}
            className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white"
          >
            <option value="seller_document">Seller Document (KYC/FSSAI/Organic)</option>
            <option value="lab_report">Lab Report</option>
            <option value="seller_media">Seller / Farm Media</option>
            <option value="product_staging">Product Image Staging</option>
            <option value="customer_disclosure">Customer Disclosure Copy</option>
            <option value="order_evidence">Order / POD Evidence</option>
          </select>
        </label>
        <label className="text-xs text-slate-300">
          <span className="text-slate-400">Record UUID</span>
          <input
            placeholder="00000000-0000-..."
            value={targetId}
            onChange={(e) => setTargetId(e.target.value)}
            className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white"
          />
        </label>
        <label className="text-xs text-slate-300">
          <span className="text-slate-400">Reason (revoke / legal)</span>
          <input
            placeholder="Mandatory min 10 chars for legal"
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white"
          />
        </label>
        <label className="text-xs text-slate-300">
          <span className="text-slate-400">Legal Order Ref (erasure)</span>
          <input
            placeholder="Case / Request ID"
            value={orderRef}
            onChange={(e) => setOrderRef(e.target.value)}
            className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white"
          />
        </label>
      </div>

      <div className="flex flex-wrap gap-2">
        <button disabled={busy} onClick={() => void handleView(false)} className="inline-flex items-center gap-1.5 rounded-lg bg-blue-600 px-3 py-1.5 text-xs font-medium text-white hover:bg-blue-500 disabled:opacity-50">
          <Eye className="h-3.5 w-3.5" /> Preview (Signed URL)
        </button>
        <button disabled={busy} onClick={() => void handleView(true)} className="inline-flex items-center gap-1.5 rounded-lg border border-white/15 bg-white/5 px-3 py-1.5 text-xs text-slate-200 hover:bg-white/10 disabled:opacity-50">
          <Download className="h-3.5 w-3.5" /> Download
        </button>
        {targetType === 'product_staging' && (
          <button disabled={busy} onClick={() => void handlePromoteProductImage()} className="inline-flex items-center gap-1.5 rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-medium text-white hover:bg-emerald-500 disabled:opacity-50">
            <Upload className="h-3.5 w-3.5" /> Promote to Public CDN
          </button>
        )}
        {targetType === 'customer_disclosure' && (
          <>
            <button disabled={busy} onClick={() => void handleDisclosureAction('publish')} className="inline-flex items-center gap-1.5 rounded-lg bg-emerald-600 px-3 py-1.5 text-xs font-medium text-white hover:bg-emerald-500 disabled:opacity-50">
              <CheckCircle2 className="h-3.5 w-3.5" /> Publish Disclosure
            </button>
            <button disabled={busy} onClick={() => void handleDisclosureAction('revoke')} className="inline-flex items-center gap-1.5 rounded-lg bg-amber-600 px-3 py-1.5 text-xs font-medium text-white hover:bg-amber-500 disabled:opacity-50">
              <ShieldAlert className="h-3.5 w-3.5" /> Revoke Disclosure
            </button>
          </>
        )}
        <button disabled={busy} onClick={() => void handleLegalAction('restrict')} className="inline-flex items-center gap-1.5 rounded-lg border border-amber-400/35 bg-amber-500/10 px-3 py-1.5 text-xs text-amber-200 hover:bg-amber-500/20 disabled:opacity-50">
          <Lock className="h-3.5 w-3.5" /> Legal Restrict
        </button>
        <button disabled={busy} onClick={() => void handleLegalAction('restore')} className="inline-flex items-center gap-1.5 rounded-lg border border-sky-400/35 bg-sky-500/10 px-3 py-1.5 text-xs text-sky-200 hover:bg-sky-500/20 disabled:opacity-50">
          Restore Restricted
        </button>
        <button disabled={busy} onClick={() => void handleLegalAction('erase')} className="inline-flex items-center gap-1.5 rounded-lg border border-red-400/35 bg-red-500/10 px-3 py-1.5 text-xs text-red-200 hover:bg-red-500/20 disabled:opacity-50">
          Legal Erase PII + Queue Storage
        </button>
      </div>

      {msg && <div className="rounded-lg border border-white/10 bg-plaz-navy-950/70 p-3 text-xs text-sky-200">{msg}</div>}
      {signedUrl && (
        <a href={signedUrl} target="_blank" rel="noreferrer" className="inline-block text-xs font-medium text-emerald-300 underline">
          Open temporary signed URL (expires automatically) →
        </a>
      )}
    </div>
  );
}

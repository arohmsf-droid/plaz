'use client';

import { useEffect, useRef, useState, type FormEvent } from 'react';
import { FileUp, ShieldCheck, X } from 'lucide-react';
import type { PlazStorageBucket, SellerMediaCategory } from '@plaz/types';
import {
  mediaPathBuilders,
  mediaUploadLimitMap,
  validateFileSizeAndType,
} from '@plaz/validation';
import {
  createBrowserSupabaseClient,
  fetchSellerOwnProducts,
  isSupabaseConfigured,
  uploadMediaWithRetry,
  type SellerProductRow,
} from '@plaz/api';

interface MediaUploaderProps {
  mode: 'identity_doc' | 'regulatory_doc' | 'lab_report' | 'seller_media' | 'product_staging';
  title: string;
  allowPdf: boolean;
  initialProductId?: string;
}

export function MediaUploader({ mode, title, allowPdf, initialProductId = '' }: MediaUploaderProps) {
  const [file, setFile] = useState<File | null>(null);
  const [previewUrl, setPreviewUrl] = useState<string | null>(null);
  const [progress, setProgress] = useState(0);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [errorMsg, setErrorMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  const [docType, setDocType] = useState(mode === 'identity_doc' ? 'pan' : 'fssai_license');
  const [docNumber, setDocNumber] = useState('');
  const [facilityId, setFacilityId] = useState('');
  const [premisesLabel, setPremisesLabel] = useState('');
  const [certScope, setCertScope] = useState('');
  const [replacesDocumentId, setReplacesDocumentId] = useState('');
  const [nextVersion, setNextVersion] = useState(1);
  const [productId, setProductId] = useState(initialProductId);
  const [sellerProducts, setSellerProducts] = useState<SellerProductRow[]>([]);
  const [batchId, setBatchId] = useState('');
  const [sampleLabel, setSampleLabel] = useState('');
  const [mediaCategory, setMediaCategory] = useState<SellerMediaCategory>('farm');
  const [imageRole, setImageRole] = useState<'gallery' | 'packaging_label' | 'verification'>('gallery');

  const abortRef = useRef<AbortController | null>(null);
  const fileInputRef = useRef<HTMLInputElement | null>(null);

  useEffect(() => {
    setProductId(initialProductId);
  }, [initialProductId]);

  useEffect(() => {
    if ((mode !== 'product_staging' && mode !== 'lab_report') || !isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    void fetchSellerOwnProducts(supabase).then((res) => {
      if (!res.error && res.data) {
        setSellerProducts(res.data);
        const firstId = res.data[0]?.id;
        if (!initialProductId && firstId) {
          setProductId((prev) => prev || firstId);
        }
      }
    });
  }, [mode, initialProductId]);

  const bucket: PlazStorageBucket =
    mode === 'identity_doc'
      ? 'identity-documents'
      : mode === 'regulatory_doc' || mode === 'lab_report'
        ? 'verification-documents'
        : mode === 'seller_media'
          ? 'seller-media'
          : 'product-media-staging';

  const maxBytes = mediaUploadLimitMap[bucket as keyof typeof mediaUploadLimitMap];

  function handleFileChange(next: File | null) {
    setErrorMsg(null);
    setStatusMsg(null);
    if (previewUrl) URL.revokeObjectURL(previewUrl);
    if (!next) {
      setFile(null);
      setPreviewUrl(null);
      return;
    }
    const check = validateFileSizeAndType({
      fileName: next.name,
      mimeType: next.type,
      sizeBytes: next.size,
      maxBytes,
      allowPdf,
    });
    if (!check.ok) {
      setErrorMsg(check.error);
      setFile(null);
      setPreviewUrl(null);
      return;
    }
    setFile(next);
    if (next.type.startsWith('image/')) {
      setPreviewUrl(URL.createObjectURL(next));
    } else {
      setPreviewUrl(null);
    }
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    setErrorMsg(null);
    setStatusMsg(null);
    if (!file) return setErrorMsg('Select a valid file first.');

    const check = validateFileSizeAndType({
      fileName: file.name,
      mimeType: file.type,
      sizeBytes: file.size,
      maxBytes,
      allowPdf,
    });
    if (!check.ok) return setErrorMsg(check.error);

    if (!isSupabaseConfigured()) {
      setStatusMsg(
        `Validated (${check.ext.toUpperCase()}, ${(file.size / 1024).toFixed(0)} KB) for bucket "${bucket}". Connect Supabase Cloud & apply 00015 to execute live upload + ClamAV scan.`,
      );
      return;
    }

    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { data: seller } = await supabase.from('sellers').select('id').single();
    if (!seller) return setErrorMsg('Complete Seller Onboarding first.');

    const recordId = crypto.randomUUID();
    let path = '';
    if (mode === 'identity_doc') {
      path = mediaPathBuilders.identityDocument(seller.id, recordId, check.ext);
    } else if (mode === 'regulatory_doc' || mode === 'lab_report') {
      path = mediaPathBuilders.verificationSellerDoc(seller.id, recordId, check.ext);
    } else if (mode === 'seller_media') {
      path = mediaPathBuilders.sellerMedia(seller.id, mediaCategory, recordId, check.ext);
    } else {
      if (!productId.trim()) return setErrorMsg('Enter the Product UUID first.');
      path = mediaPathBuilders.productStaging(seller.id, productId.trim(), recordId, check.ext);
    }

    const controller = new AbortController();
    abortRef.current = controller;
    setBusy(true);
    setProgress(0);

    const res = await uploadMediaWithRetry({
      supabase,
      bucket,
      path,
      file,
      contentType: file.type,
      signal: controller.signal,
      onProgress: setProgress,
      commitMetadata: async (checksumHex) => {
        if (mode === 'identity_doc' || mode === 'regulatory_doc') {
          const replacesId = replacesDocumentId.trim() || null;
          let resolvedVersion = Math.max(1, nextVersion);
          if (replacesId) {
            const { data: prevDoc } = await supabase
              .from('seller_documents')
              .select('version')
              .eq('id', replacesId)
              .eq('seller_id', seller.id)
              .maybeSingle();
            if (prevDoc?.version) {
              resolvedVersion = Number(prevDoc.version) + 1;
            }
          }
          return await supabase.from('seller_documents').insert({
            id: recordId,
            seller_id: seller.id,
            facility_id: facilityId.trim() || null,
            bucket_name: bucket,
            document_scope: mode === 'identity_doc' ? 'identity' : 'regulatory',
            document_type: docType,
            document_number: docNumber.trim() || null,
            premises_label: premisesLabel.trim() || null,
            certification_scope: certScope.trim() || null,
            replaces_document_id: replacesId,
            version: resolvedVersion,
            storage_path: path,
            mime_type: file.type,
            file_size_bytes: file.size,
            sha256_checksum: checksumHex,
            status: 'pending',
          });
        }
        if (mode === 'lab_report') {
          return await supabase.from('lab_reports').insert({
            id: recordId,
            seller_id: seller.id,
            product_id: productId.trim() || null,
            batch_id: batchId.trim() || null,
            sample_id_label: sampleLabel.trim() || null,
            lab_name: docType || 'Accredited Lab',
            report_number: docNumber.trim() || `LR-${Date.now()}`,
            reported_at: new Date().toISOString().slice(0, 10),
            bucket_name: bucket,
            storage_path: path,
            mime_type: file.type,
            file_size_bytes: file.size,
            sha256_checksum: checksumHex,
            status: 'pending',
          });
        }
        if (mode === 'seller_media') {
          return await supabase.from('seller_media').insert({
            id: recordId,
            seller_id: seller.id,
            facility_id: facilityId.trim() || null,
            category: mediaCategory,
            bucket_name: bucket,
            storage_path: path,
            mime_type: file.type,
            file_size_bytes: file.size,
            sha256_checksum: checksumHex,
          });
        }
        return await supabase.from('product_images').insert({
          id: recordId,
          product_id: productId.trim(),
          staging_bucket: bucket,
          staging_path: path,
          storage_path: path,
          image_role: imageRole,
          mime_type: file.type,
          file_size_bytes: file.size,
          sha256_checksum: checksumHex,
        });
      },
    });

    setBusy(false);
    if (!res.ok) {
      setErrorMsg(
        res.error ??
          `Upload validation did not pass (status: ${res.scanStatus ?? 'scan_failed'}). Image remains non-public until validated clean.`,
      );
    } else {
      if (previewUrl) URL.revokeObjectURL(previewUrl);
      setPreviewUrl(null);
      setFile(null);
      if (fileInputRef.current) fileInputRef.current.value = '';
      setStatusMsg(
        `Uploaded securely to "${bucket}". Malware scan status: ${res.scanStatus}. Files remain private until Admin approval.`,
      );
    }
  }

  return (
    <form onSubmit={handleSubmit} className="plaz-panel space-y-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <FileUp className="h-4 w-4 text-emerald-400" />
          <span>{title}</span>
        </div>
        <span className="inline-flex items-center gap-1 rounded bg-white/5 px-2 py-0.5 text-[10px] text-slate-300">
          <ShieldCheck className="h-3 w-3 text-sky-400" />
          {bucket} • max {(maxBytes / (1024 * 1024)).toFixed(0)} MB
        </span>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {(mode === 'identity_doc' || mode === 'regulatory_doc') && (
          <select value={docType} onChange={(e) => setDocType(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white">
            {mode === 'identity_doc' ? (
              <>
                <option value="pan">PAN Document</option>
                <option value="id_proof">Aadhaar / Authorised ID</option>
                <option value="bank_verification">Bank Verification Evidence</option>
                <option value="business_registration">Business Registration</option>
              </>
            ) : (
              <>
                <option value="fssai_license">FSSAI Licence (Premises)</option>
                <option value="gst_certificate">GST Registration Certificate</option>
                <option value="organic_certificate">Organic Certificate (Scoped)</option>
                <option value="farm_registration">Farm Registration</option>
                <option value="regulatory_certificate">Other Regulatory Certificate</option>
              </>
            )}
          </select>
        )}

        {mode === 'seller_media' && (
          <select value={mediaCategory} onChange={(e) => setMediaCategory(e.target.value as SellerMediaCategory)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white">
            <option value="profile">Profile Photo</option>
            <option value="storefront">Storefront</option>
            <option value="farm">Farm</option>
            <option value="crop_cultivation">Crop &amp; Cultivation</option>
            <option value="livestock_dairy">Livestock &amp; Dairy</option>
            <option value="production_unit">Food Production Unit</option>
            <option value="kitchen">Kitchen</option>
            <option value="machinery">Machinery &amp; Equipment</option>
            <option value="hygiene_sanitation">Hygiene &amp; Sanitation</option>
            <option value="packaging_storage">Packaging &amp; Storage</option>
          </select>
        )}

        {mode === 'product_staging' && (
          <select value={imageRole} onChange={(e) => setImageRole(e.target.value as typeof imageRole)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white">
            <option value="gallery">Product Gallery</option>
            <option value="packaging_label">Packaging &amp; Label</option>
            <option value="verification">Product Verification Photo</option>
          </select>
        )}

        {(mode === 'identity_doc' || mode === 'regulatory_doc' || mode === 'lab_report') && (
          <input placeholder={mode === 'lab_report' ? 'Report Number' : 'Document Number'} value={docNumber} onChange={(e) => setDocNumber(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
        )}

        {(mode === 'identity_doc' || mode === 'regulatory_doc') && (
          <input
            placeholder="Replaces Rejected Doc UUID (optional)"
            value={replacesDocumentId}
            onChange={(e) => {
              setReplacesDocumentId(e.target.value);
              if (!e.target.value.trim()) setNextVersion(1);
            }}
            className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
          />
        )}

        {(mode === 'regulatory_doc' || mode === 'seller_media') && (
          <input placeholder="Facility / Farm UUID (optional)" value={facilityId} onChange={(e) => setFacilityId(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
        )}

        {mode === 'regulatory_doc' && (
          <>
            <input placeholder="Licensed Premises Label (FSSAI)" value={premisesLabel} onChange={(e) => setPremisesLabel(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
            <input placeholder="Certification Scope (Organic)" value={certScope} onChange={(e) => setCertScope(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
          </>
        )}

        {(mode === 'lab_report' || mode === 'product_staging') && (
          <select
            aria-label="Select Product"
            value={productId}
            onChange={(e) => setProductId(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
          >
            <option value="">
              {sellerProducts.length === 0 ? 'Create a product first' : 'Select a product...'}
            </option>
            {sellerProducts.map((p) => (
              <option key={p.id} value={p.id}>
                {p.name} ({p.sku})
              </option>
            ))}
          </select>
        )}

        {mode === 'lab_report' && (
          <>
            <input placeholder="Batch UUID (optional)" value={batchId} onChange={(e) => setBatchId(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
            <input placeholder="Sample ID Label" value={sampleLabel} onChange={(e) => setSampleLabel(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white" />
          </>
        )}

        <input
          ref={fileInputRef}
          type="file"
          accept={allowPdf ? '.pdf,image/jpeg,image/png,image/webp' : 'image/jpeg,image/png,image/webp'}
          onChange={(e) => handleFileChange(e.target.files?.[0] ?? null)}
          className="text-xs text-slate-300"
        />
      </div>

      {previewUrl && (
        <div className="flex items-center gap-3">
          {/* eslint-disable-next-line @next/next/no-img-element */}
          <img src={previewUrl} alt="Preview" className="h-16 w-16 rounded-lg border border-white/15 object-cover" />
          <span className="text-[11px] text-slate-400">Preview ready (originals preserved unmodified for verification)</span>
        </div>
      )}

      {busy && (
        <div className="flex items-center gap-3">
          <div className="h-2 flex-1 overflow-hidden rounded bg-white/10">
            <div className="h-full bg-emerald-500 transition-all" style={{ width: `${progress}%` }} />
          </div>
          <button type="button" onClick={() => abortRef.current?.abort()} className="inline-flex items-center gap-1 text-xs text-red-300">
            <X className="h-3.5 w-3.5" /> Cancel
          </button>
        </div>
      )}

      <button disabled={busy} type="submit" className="rounded-lg bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-500 disabled:opacity-50">
        {busy ? `Uploading ${progress}%…` : 'Validate, Upload & Queue Scan'}
      </button>

      {errorMsg && <div className="rounded-lg border border-red-400/35 bg-red-500/15 p-3 text-xs text-red-100">{errorMsg}</div>}
      {statusMsg && <div className="rounded-lg border border-sky-400/35 bg-sky-500/10 p-3 text-xs text-sky-100">{statusMsg}</div>}
    </form>
  );
}

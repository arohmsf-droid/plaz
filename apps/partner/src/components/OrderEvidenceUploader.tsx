'use client';

import { useState, type FormEvent } from 'react';
import { Camera } from 'lucide-react';
import type { OrderEvidenceStage } from '@plaz/types';
import {
  mediaPathBuilders,
  mediaUploadLimitMap,
  validateFileSizeAndType,
} from '@plaz/validation';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  uploadMediaWithRetry,
} from '@plaz/api';

interface OrderEvidenceUploaderProps {
  defaultStage: OrderEvidenceStage;
  title: string;
}

export function OrderEvidenceUploader({ defaultStage, title }: OrderEvidenceUploaderProps) {
  const [orderId, setOrderId] = useState('');
  const [assignmentId, setAssignmentId] = useState('');
  const [stage, setStage] = useState<OrderEvidenceStage>(defaultStage);
  const [file, setFile] = useState<File | null>(null);
  const [notes, setNotes] = useState('');
  const [progress, setProgress] = useState(0);
  const [msg, setMsg] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    if (!file) return setMsg('Select or capture an image/PDF first.');
    const check = validateFileSizeAndType({
      fileName: file.name,
      mimeType: file.type,
      sizeBytes: file.size,
      maxBytes: mediaUploadLimitMap['order-evidence'],
      allowPdf: true,
    });
    if (!check.ok) return setMsg(check.error);

    if (!isSupabaseConfigured()) {
      setMsg(`Validated ${check.ext.toUpperCase()} for order-evidence (${stage}). Connect Supabase Cloud + 00015 to upload and trigger ClamAV scan.`);
      return;
    }

    if (!orderId.trim()) return setMsg('Enter the Order UUID.');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { data: { user } } = await supabase.auth.getUser();
    if (!user) return setMsg('Sign in first.');

    const evId = crypto.randomUUID();
    const path = mediaPathBuilders.orderEvidence(orderId.trim(), stage, evId, check.ext);
    setBusy(true);
    const res = await uploadMediaWithRetry({
      supabase,
      bucket: 'order-evidence',
      path,
      file,
      contentType: file.type,
      onProgress: setProgress,
      commitMetadata: async (checksumHex) =>
        await supabase.from('order_evidence').insert({
          id: evId,
          order_id: orderId.trim(),
          assignment_id: assignmentId.trim() || null,
          stage,
          bucket_name: 'order-evidence',
          storage_path: path,
          mime_type: file.type,
          file_size_bytes: file.size,
          sha256_checksum: checksumHex,
          notes: notes.trim() || null,
          uploaded_by: user.id,
        }),
    });
    setBusy(false);
    setMsg(res.ok ? `Evidence uploaded (scan status: ${res.scanStatus}).` : `Failed: ${res.error}`);
  }

  return (
    <form onSubmit={onSubmit} className="plaz-panel space-y-3 p-5 text-xs">
      <div className="flex items-center gap-2 text-sm font-semibold text-white">
        <Camera className="h-4 w-4 text-amber-300" />
        <span>{title}</span>
      </div>
      <div className="grid gap-3 sm:grid-cols-2">
        <input placeholder="Order UUID" value={orderId} onChange={(e) => setOrderId(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white" />
        <input placeholder="Assignment UUID (optional)" value={assignmentId} onChange={(e) => setAssignmentId(e.target.value)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white" />
        <select value={stage} onChange={(e) => setStage(e.target.value as OrderEvidenceStage)} className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white">
          <option value="packing">Packing Photo</option>
          <option value="dispatch">Dispatch Photo</option>
          <option value="hub_receiving">Hub Receiving</option>
          <option value="delivery_pod">Proof of Delivery (POD)</option>
          <option value="damage">Damage Evidence</option>
          <option value="complaint">Complaint Evidence</option>
          <option value="return_refund">Return / Refund Evidence</option>
        </select>
        <input type="file" accept=".pdf,image/jpeg,image/png,image/webp" capture="environment" onChange={(e) => setFile(e.target.files?.[0] ?? null)} className="text-slate-300" />
      </div>
      <textarea placeholder="Notes / damage details (optional)" rows={2} value={notes} onChange={(e) => setNotes(e.target.value)} className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white" />
      <button disabled={busy} type="submit" className="rounded-lg bg-amber-600 px-4 py-2 font-semibold text-white hover:bg-amber-500 disabled:opacity-50">
        {busy ? `Uploading ${progress}%…` : 'Upload Order Evidence'}
      </button>
      {msg && <p className="text-sky-200">{msg}</p>}
    </form>
  );
}

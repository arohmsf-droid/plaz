'use client';

import { useState, type FormEvent } from 'react';
import { complaintSchema, mediaUploadLimitMap, validateFileSizeAndType } from '@plaz/validation';

export default function SupportPage() {
  const [subject, setSubject] = useState('');
  const [description, setDescription] = useState('');
  const [category, setCategory] = useState<'quality' | 'delivery' | 'payment' | 'refund' | 'compliance'>('quality');
  const [evidenceFile, setEvidenceFile] = useState<File | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  function handleSubmit(e: FormEvent) {
    e.preventDefault();
    const parsed = complaintSchema.safeParse({ subject, description, category, priority: 'normal' });
    if (!parsed.success) return setMsg(parsed.error.issues[0]?.message ?? 'Invalid complaint input');
    if (evidenceFile) {
      const fileCheck = validateFileSizeAndType({
        fileName: evidenceFile.name,
        mimeType: evidenceFile.type,
        sizeBytes: evidenceFile.size,
        maxBytes: mediaUploadLimitMap['order-evidence'],
        allowPdf: true,
      });
      if (!fileCheck.ok) return setMsg(fileCheck.error);
    }
    setMsg('Ticket & evidence validated! Connect Supabase Cloud to persist to public.complaints and upload to private bucket `order-evidence`.');
  }

  return (
    <div className="mx-auto max-w-2xl">
      <div className="plaz-panel p-6">
        <h1 className="text-xl font-semibold text-white">Customer Support &amp; Disputes</h1>
        <p className="mt-1 text-xs text-slate-400">
          Report quality, delivery, payment, refund, or compliance concerns directly to PLAZ ops.
        </p>
        {msg && (
          <div className="mt-4 rounded-lg border border-sky-400/30 bg-sky-500/10 p-3 text-xs text-sky-100">
            {msg}
          </div>
        )}
        <form onSubmit={handleSubmit} className="mt-4 space-y-4">
          <select
            value={category}
            onChange={(e) => setCategory(e.target.value as typeof category)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
          >
            <option value="quality">Product Quality</option>
            <option value="delivery">Delivery &amp; Hub</option>
            <option value="payment">Payment</option>
            <option value="refund">Refund</option>
            <option value="compliance">Compliance / Verification Claim</option>
          </select>
          <input
            placeholder="Subject"
            required
            value={subject}
            onChange={(e) => setSubject(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
          />
          <textarea
            placeholder="Describe the issue clearly..."
            required
            rows={4}
            value={description}
            onChange={(e) => setDescription(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
          />
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block text-slate-400">
              Supporting photo / PDF evidence (optional, max 8 MB, no video)
            </span>
            <input
              type="file"
              accept=".pdf,image/jpeg,image/png,image/webp"
              onChange={(e) => setEvidenceFile(e.target.files?.[0] ?? null)}
              className="text-xs text-slate-300"
            />
          </label>
          <button
            type="submit"
            className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-500"
          >
            Submit Support Ticket
          </button>
        </form>
      </div>
    </div>
  );
}

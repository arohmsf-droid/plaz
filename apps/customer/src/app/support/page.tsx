'use client';

import { useCallback, useEffect, useRef, useState, type FormEvent } from 'react';
import { complaintSchema, mediaUploadLimitMap, validateFileSizeAndType } from '@plaz/validation';
import {
  createBrowserSupabaseClient,
  createCustomerComplaint,
  fetchCustomerComplaints,
  isSupabaseConfigured,
  type CustomerComplaintCategory,
  type CustomerComplaintRow,
} from '@plaz/api';

export default function SupportPage() {
  const [subject, setSubject] = useState('');
  const [description, setDescription] = useState('');
  const [category, setCategory] = useState<CustomerComplaintCategory>('quality');
  const [evidenceFile, setEvidenceFile] = useState<File | null>(null);
  const [submitting, setSubmitting] = useState(false);
  const [tickets, setTickets] = useState<CustomerComplaintRow[]>([]);
  const [status, setStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);
  const inFlightRef = useRef(false);

  const loadTickets = useCallback(async () => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await fetchCustomerComplaints(supabase);
    if (!res.error && res.data) setTickets(res.data);
  }, []);

  useEffect(() => {
    void loadTickets();
  }, [loadTickets]);

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (inFlightRef.current || submitting) return;
    setStatus(null);

    const parsed = complaintSchema.safeParse({ subject, description, category, priority: 'normal' });
    if (!parsed.success) {
      setStatus({ type: 'err', msg: parsed.error.issues[0]?.message ?? 'Invalid complaint input.' });
      return;
    }
    if (evidenceFile) {
      setStatus({
        type: 'err',
        msg: 'Evidence file attachments are temporarily disabled until malware scanning is connected. Clear the attachment to submit a text support ticket.',
      });
      return;
    }

    if (!isSupabaseConfigured()) {
      setStatus({ type: 'err', msg: 'Supabase Cloud is not configured.' });
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setStatus({ type: 'err', msg: 'Supabase client unavailable.' });
      return;
    }

    inFlightRef.current = true;
    setSubmitting(true);
    const res = await createCustomerComplaint(supabase, {
      category,
      subject,
      description,
      priority: 'normal',
    });
    setSubmitting(false);
    inFlightRef.current = false;

    if (res.error || !res.data) {
      // Preserve entered subject/description on failure!
      setStatus({ type: 'err', msg: res.error ?? 'Failed to submit support ticket.' });
      return;
    }

    setSubject('');
    setDescription('');
    setEvidenceFile(null);
    setStatus({
      type: 'ok',
      msg: `Support ticket ${res.data.ticket_number} submitted successfully (status: ${res.data.status}).`,
    });
    await loadTickets();
  }

  return (
    <div className="mx-auto max-w-2xl space-y-6">
      <div className="plaz-panel p-6">
        <h1 className="text-xl font-semibold text-white">Customer Support &amp; Disputes</h1>
        <p className="mt-1 text-xs text-slate-400">
          Report quality, delivery, payment, refund, or compliance concerns directly to PLAZ ops.
        </p>
        {status && (
          <div
            className={`mt-4 rounded-lg border p-3 text-xs ${
              status.type === 'ok'
                ? 'border-emerald-400/30 bg-emerald-500/10 text-emerald-100'
                : 'border-rose-400/30 bg-rose-500/10 text-rose-100'
            }`}
          >
            {status.msg}
          </div>
        )}
        <form onSubmit={handleSubmit} className="mt-4 space-y-4">
          <select
            value={category}
            onChange={(e) => setCategory(e.target.value as CustomerComplaintCategory)}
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
            disabled={submitting}
            className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-500 disabled:opacity-50"
          >
            {submitting ? 'Submitting...' : 'Submit Support Ticket'}
          </button>
        </form>
      </div>

      {tickets.length > 0 && (
        <div className="plaz-panel space-y-3 p-6 text-xs">
          <h2 className="text-sm font-semibold text-white">Your Recent Support Tickets</h2>
          {tickets.map((t) => (
            <div key={t.id} className="space-y-1 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <strong className="text-white">
                  {t.ticket_number} — {t.subject}
                </strong>
                <span className="rounded border border-sky-400/30 bg-sky-500/15 px-2 py-0.5 text-[10px] text-sky-200">
                  {t.status}
                </span>
              </div>
              <p className="text-slate-400">{t.description}</p>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

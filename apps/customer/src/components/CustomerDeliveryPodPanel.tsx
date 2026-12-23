'use client';

import { useState } from 'react';
import { AlertCircle, CheckCircle2, MapPin } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  customerReportDeliveryIssue,
  customerSetDeliveryAuthorisation,
  requestSignedMediaUrl,
  type CustomerDeliveryAuthorisation,
  type DeliveryIssueType,
  type DeliveryPodRecord,
} from '@plaz/api';

interface Props {
  orderId: string;
  orderStatus: string;
  authorisation?: CustomerDeliveryAuthorisation;
  pod?: DeliveryPodRecord;
  onChanged: () => Promise<void>;
}

export function CustomerDeliveryPodPanel({ orderId, orderStatus, authorisation, pod, onChanged }: Props) {
  const [dropLocation, setDropLocation] = useState(authorisation?.drop_location ?? '');
  const [dropInstructions, setDropInstructions] = useState(authorisation?.drop_instructions ?? '');
  const [ack1, setAck1] = useState(false);
  const [ack2, setAck2] = useState(false);
  const [ack3, setAck3] = useState(false);
  const [ack4, setAck4] = useState(false);
  const [ack5, setAck5] = useState(false);

  const [issueOpen, setIssueOpen] = useState(false);
  const [issueType, setIssueType] = useState<DeliveryIssueType>('parcel_not_received');
  const [issueDesc, setIssueDesc] = useState('');

  const [busy, setBusy] = useState(false);
  const [photoUrl, setPhotoUrl] = useState<string | null>(null);
  const [photoExpires, setPhotoExpires] = useState<number | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  async function viewPodPhoto() {
    if (!pod) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    const res = await requestSignedMediaUrl({
      supabase,
      targetType: 'order_evidence',
      targetId: pod.evidence_id,
    });
    setBusy(false);
    if (res.error || !res.url) {
      setError(res.error ?? 'Unable to load signed delivery photo URL.');
      return;
    }
    setPhotoUrl(res.url);
    setPhotoExpires(res.expiresInSeconds ?? 300);
  }

  const canEditAuth = orderStatus !== 'delivered' && orderStatus !== 'cancelled';

  async function saveAuth() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    setMsg(null);
    const res = await customerSetDeliveryAuthorisation(supabase, {
      orderId,
      dropLocation,
      dropInstructions,
      ackLeaveParcel: ack1,
      ackNoWait: ack2,
      ackNotifyAfter: ack3,
      ackAccessibleLocation: ack4,
      ackUnattendedRisks: ack5,
    });
    setBusy(false);
    if (res.error) setError(res.error);
    else {
      setMsg('Drop-and-Go doorstep authorisation saved.');
      await onChanged();
    }
  }

  async function submitIssue() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    setMsg(null);
    const res = await customerReportDeliveryIssue(supabase, orderId, issueType, issueDesc);
    setBusy(false);
    if (res.error || !res.data) setError(res.error ?? 'Failed to report delivery issue.');
    else {
      setMsg(`Delivery issue reported (${res.data.ticket_number}). Our team will review POD evidence.`);
      setIssueDesc('');
      setIssueOpen(false);
    }
  }

  return (
    <div className="space-y-2.5 border-t border-white/5 pt-2.5 text-[11px]">
      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2 text-emerald-100">{msg}</div>}

      {authorisation && (
        <div className="flex items-start gap-2 rounded border border-emerald-400/25 bg-emerald-500/10 p-2 text-emerald-100">
          <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0" />
          <div>
            <strong>Drop-and-Go Authorised</strong> ({authorisation.consent_version}):{' '}
            {authorisation.drop_location}
            {authorisation.drop_instructions ? ` — ${authorisation.drop_instructions}` : ''}
          </div>
        </div>
      )}

      {canEditAuth && !authorisation && (
        <div className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3">
          <div className="flex items-center gap-1.5 font-semibold text-white">
            <MapPin className="h-3.5 w-3.5 text-sky-300" />
            <span>Authorise Morning Drop-and-Go Delivery (5:00–7:00 AM)</span>
          </div>
          <div className="grid gap-2 sm:grid-cols-2">
            <input
              placeholder="Authorised drop location (e.g., Gate milk box)"
              value={dropLocation}
              onChange={(e) => setDropLocation(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
            />
            <input
              placeholder="Extra drop instructions (optional)"
              value={dropInstructions}
              onChange={(e) => setDropInstructions(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
            />
          </div>
          <div className="space-y-1 text-slate-300">
            <label className="flex items-start gap-2">
              <input type="checkbox" checked={ack1} onChange={(e) => setAck1(e.target.checked)} />
              <span>PLAZ may leave the parcel at my designated doorstep/drop location.</span>
            </label>
            <label className="flex items-start gap-2">
              <input type="checkbox" checked={ack2} onChange={(e) => setAck2(e.target.checked)} />
              <span>My availability is not required; the delivery partner will not wait.</span>
            </label>
            <label className="flex items-start gap-2">
              <input type="checkbox" checked={ack3} onChange={(e) => setAck3(e.target.checked)} />
              <span>PLAZ will notify me with delivery confirmation and photograph after drop-off.</span>
            </label>
            <label className="flex items-start gap-2">
              <input type="checkbox" checked={ack4} onChange={(e) => setAck4(e.target.checked)} />
              <span>I am providing a suitable and accessible drop location.</span>
            </label>
            <label className="flex items-start gap-2">
              <input type="checkbox" checked={ack5} onChange={(e) => setAck5(e.target.checked)} />
              <span>I acknowledge the security and food-safety risks of unattended delivery.</span>
            </label>
          </div>
          <button
            type="button"
            disabled={busy}
            onClick={() => void saveAuth()}
            className="rounded bg-emerald-600 px-3 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
          >
            Save Drop-and-Go Authorisation
          </button>
        </div>
      )}

      {pod && (
        <div className="space-y-2 rounded border border-sky-400/25 bg-sky-500/10 p-2.5 text-sky-100">
          <div>
            <strong>Proof of Delivery Recorded</strong> at{' '}
            {new Date(pod.delivered_at).toLocaleString('en-IN')} · Drop: {pod.drop_location_snapshot}
            {pod.delivery_note ? ` · Note: ${pod.delivery_note}` : ''}
          </div>
          <div className="flex flex-wrap items-center gap-2">
            <button
              type="button"
              disabled={busy}
              onClick={() => void viewPodPhoto()}
              className="rounded border border-sky-300/40 bg-sky-500/20 px-2.5 py-1 text-[11px] font-medium text-white hover:bg-sky-500/30 disabled:opacity-50"
            >
              {photoUrl ? 'Refresh Delivery Photo' : 'View Delivery Photo'}
            </button>
            {photoExpires !== null && (
              <span className="text-[10px] text-slate-300">
                Secure signed link expires in {photoExpires}s
              </span>
            )}
          </div>
          {photoUrl && (
            <img
              src={photoUrl}
              alt="Drop-and-Go delivery proof"
              className="max-h-56 rounded border border-white/15 object-contain"
            />
          )}
        </div>
      )}

      <div className="flex items-center gap-2">
        <button
          type="button"
          onClick={() => setIssueOpen((v) => !v)}
          className="inline-flex items-center gap-1 text-amber-300 underline"
        >
          <AlertCircle className="h-3.5 w-3.5" />
          Report missing or incorrect delivery
        </button>
      </div>

      {issueOpen && (
        <div className="space-y-2 rounded border border-amber-400/25 bg-plaz-navy-950/70 p-3">
          <div className="grid gap-2 sm:grid-cols-3">
            <select
              value={issueType}
              onChange={(e) => setIssueType(e.target.value as DeliveryIssueType)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
            >
              <option value="parcel_not_received">Parcel not received</option>
              <option value="wrong_drop_location">Wrong drop location</option>
              <option value="missing_items">Missing items</option>
              <option value="damaged_parcel">Damaged parcel</option>
              <option value="other">Other delivery issue</option>
            </select>
            <input
              placeholder="Describe the issue (min 5 chars)"
              value={issueDesc}
              onChange={(e) => setIssueDesc(e.target.value)}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white sm:col-span-2"
            />
          </div>
          <button
            type="button"
            disabled={busy}
            onClick={() => void submitIssue()}
            className="rounded bg-amber-600 px-3 py-1 font-medium text-white hover:bg-amber-500 disabled:opacity-50"
          >
            Submit Delivery Issue
          </button>
        </div>
      )}
    </div>
  );
}

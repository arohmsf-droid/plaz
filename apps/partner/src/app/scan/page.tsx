'use client';

import { useEffect, useRef, useState, type FormEvent } from 'react';
import { QrCode, ShieldAlert } from 'lucide-react';
import { custodyScanSchema, type CustodyScanInput } from '@plaz/validation';
import {
  advanceShipmentStatus,
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  parseShipmentQrPayload,
  updatePartnerAssignmentStatus,
  type ShipmentStatus,
} from '@plaz/api';

const STAGE_TO_SHIPMENT_STATUS: Partial<Record<CustodyScanInput['stage'], ShipmentStatus>> = {
  origin_hub_received: 'received_at_origin_hub',
  sorted_dispatched: 'in_transit',
  dest_hub_received: 'received_at_destination_hub',
  out_for_delivery: 'out_for_delivery',
};

interface HubOption {
  id: string;
  code: string;
  name: string;
}

export default function CustodyScanPage() {
  const [code, setCode] = useState('');
  const [stage, setStage] = useState<CustodyScanInput['stage']>('pickup');
  const [hubId, setHubId] = useState('');
  const [note, setNote] = useState('');
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [partnerStatus, setPartnerStatus] = useState<string | null>(null);
  const [partnerCheckDone, setPartnerCheckDone] = useState(false);
  const [busy, setBusy] = useState(false);
  const [msg, setMsg] = useState<{ type: 'ok' | 'err'; text: string } | null>(null);
  const inFlightRef = useRef(false);

  useEffect(() => {
    if (!isSupabaseConfigured()) {
      setPartnerCheckDone(true);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setPartnerCheckDone(true);
      return;
    }
    void supabase
      .from('collection_hubs')
      .select('id,code,name')
      .eq('is_active', true)
      .order('code')
      .then(({ data }) => {
        if (data) setHubs(data as HubOption[]);
      });
    void (async () => {
      const { data: userData } = await supabase.auth.getUser();
      if (userData.user) {
        const { data: partnerRow } = await supabase
          .from('delivery_partners')
          .select('status')
          .eq('user_id', userData.user.id)
          .maybeSingle();
        setPartnerStatus((partnerRow as { status?: string } | null)?.status ?? null);
      }
      setPartnerCheckDone(true);
    })();
  }, []);

  const isPartnerActive = partnerStatus === 'active';

  async function onScan(e: FormEvent) {
    e.preventDefault();
    if (inFlightRef.current) {
      return;
    }
    setMsg(null);
    if (!isPartnerActive) {
      setMsg({
        type: 'err',
        text: `Custody scan is locked. Only approved active delivery partners can scan shipments (status: ${partnerStatus ?? 'unverified'}).`,
      });
      return;
    }
    const qrParsed = parseShipmentQrPayload(code);
    if (!qrParsed.ok) {
      setMsg({ type: 'err', text: qrParsed.error });
      return;
    }
    const parsed = custodyScanSchema.safeParse({ trackingNumber: qrParsed.trackingNumber, stage });
    if (!parsed.success) {
      setMsg({ type: 'err', text: parsed.error.issues[0]?.message ?? 'Invalid custody scan.' });
      return;
    }
    if (!isSupabaseConfigured()) {
      setMsg({ type: 'err', text: 'Supabase is not configured in this environment.' });
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;

    inFlightRef.current = true;
    setBusy(true);
    try {
      // RLS-enforced lookup: only returns shipments assigned to active partner (cancelled excluded)
      const { data: ship, error: sErr } = await supabase
        .from('logistics_shipments')
        .select('id,tracking_number,status')
        .eq('tracking_number', parsed.data.trackingNumber.toUpperCase())
        .maybeSingle();

      if (sErr || !ship) {
        setMsg({
          type: 'err',
          text: sErr?.message ?? 'Shipment not found or not assigned to your active partner account.',
        });
        return;
      }

      if (parsed.data.stage === 'pickup') {
        const { data: assign, error: aErr } = await supabase
          .from('delivery_assignments')
          .select('id,status')
          .eq('shipment_id', ship.id)
          .in('status', ['assigned', 'accepted'])
          .order('created_at', { ascending: false })
          .limit(1)
          .maybeSingle();
        if (aErr || !assign) {
          setMsg({
            type: 'err',
            text: aErr?.message ?? 'No active pickup assignment found for this shipment (already picked up or unassigned).',
          });
          return;
        }
        const res = await updatePartnerAssignmentStatus(supabase, assign.id, 'picked_up', note || undefined);
        if (res.error || !res.data) {
          setMsg({ type: 'err', text: res.error ?? 'Failed to confirm pickup.' });
          return;
        }
        setMsg({ type: 'ok', text: `Pickup confirmed for ${ship.tracking_number} (${res.data.status}).` });
        setCode('');
        setNote('');
        return;
      }

      const nextStatus = STAGE_TO_SHIPMENT_STATUS[parsed.data.stage];
      if (!nextStatus) {
        setMsg({ type: 'err', text: 'Unsupported scan stage.' });
        return;
      }

      if (ship.status === nextStatus) {
        setMsg({
          type: 'err',
          text: `Duplicate scan ignored: ${ship.tracking_number} is already in status ${nextStatus}.`,
        });
        return;
      }

      const res = await advanceShipmentStatus(supabase, {
        shipmentId: ship.id,
        nextStatus,
        hubId: hubId || undefined,
        note: note.trim() || undefined,
      });
      if (res.error || !res.data) {
        setMsg({ type: 'err', text: res.error ?? 'Custody transition rejected by database.' });
        return;
      }
      setMsg({
        type: 'ok',
        text: `Recorded ${ship.tracking_number}: ${res.data.from_status} → ${res.data.to_status}.`,
      });
      setCode('');
      setNote('');
    } finally {
      inFlightRef.current = false;
      setBusy(false);
    }
  }

  return (
    <div className="plaz-panel max-w-xl space-y-4 p-6">
      <div className="flex items-center gap-2 text-base font-semibold text-white">
        <QrCode className="h-5 w-5 text-amber-300" />
        <span>Custody Transfer Scan (RPC-Validated)</span>
      </div>
      <p className="text-xs text-slate-400">
        Every scan is validated server-side against your active partner assignments and the{' '}
        <code className="text-sky-200">advance_shipment_status()</code> custody state machine.
      </p>
      {partnerCheckDone && !isPartnerActive && (
        <div className="flex items-start gap-2 rounded border border-amber-400/30 bg-amber-500/10 p-3 text-xs text-amber-100">
          <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-300" />
          <span>
            Account locked for custody scans (status: <strong>{partnerStatus ?? 'not active'}</strong>
            ). Only approved active delivery partners may record pickup or hub transfers.
          </span>
        </div>
      )}
      <form onSubmit={onScan} className="space-y-3 text-sm">
        <select
          value={stage}
          onChange={(e) => setStage(e.target.value as CustodyScanInput['stage'])}
          className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
        >
          <option value="pickup">Seller Pickup</option>
          <option value="origin_hub_received">Origin Hub Receiving</option>
          <option value="sorted_dispatched">Sorted &amp; Dispatched (In Transit)</option>
          <option value="dest_hub_received">Destination Hub Receiving</option>
          <option value="out_for_delivery">Out for Delivery</option>
        </select>
        {stage !== 'pickup' && (
          <select
            value={hubId}
            onChange={(e) => setHubId(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
          >
            <option value="">Hub (optional)</option>
            {hubs.map((h) => (
              <option key={h.id} value={h.id}>
                {h.code} — {h.name}
              </option>
            ))}
          </select>
        )}
        <input
          placeholder="Scan QR payload (plaz://track/TRK-...) or type TRK-..."
          value={code}
          onChange={(e) => setCode(e.target.value)}
          className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-white"
        />
        <input
          placeholder="Optional custody note"
          value={note}
          onChange={(e) => setNote(e.target.value)}
          className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
        />
        <button
          type="submit"
          disabled={busy || !partnerCheckDone || !isPartnerActive}
          className="w-full rounded-lg bg-amber-600 py-2.5 font-semibold text-white hover:bg-amber-500 disabled:cursor-not-allowed disabled:opacity-50"
        >
          {busy ? 'Recording...' : !isPartnerActive && partnerCheckDone ? 'Partner Account Not Active' : 'Record Custody Scan'}
        </button>
      </form>
      {msg && (
        <div
          className={`rounded border p-3 text-xs ${
            msg.type === 'ok'
              ? 'border-emerald-400/30 bg-emerald-500/10 text-emerald-100'
              : 'border-rose-400/30 bg-rose-500/10 text-rose-100'
          }`}
        >
          {msg.text}
        </div>
      )}
    </div>
  );
}

'use client';

import { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, RefreshCw, Truck, Warehouse } from 'lucide-react';
import {
  adminAssignDeliveryPartner,
  advanceShipmentStatus,
  createBrowserSupabaseClient,
  fetchAdminLogisticsQueue,
  fetchShipmentCustodyEvents,
  isSupabaseConfigured,
  type ActiveHubOption,
  type DeliveryAssignmentType,
  type EligibleDeliveryPartner,
  type ShipmentAssignmentRecord,
  type ShipmentCustodyEvent,
  type ShipmentRecord,
  type ShipmentStatus,
} from '@plaz/api';

interface Props {
  mode: 'dispatch' | 'hub';
}

const HUB_NEXT_OPTIONS: Partial<Record<ShipmentStatus, ShipmentStatus[]>> = {
  awaiting_seller_dropoff: ['received_at_origin_hub', 'exception'],
  received_at_origin_hub: ['inspected', 'exception'],
  inspected: ['consolidated', 'in_transit', 'out_for_delivery', 'exception'],
  consolidated: ['in_transit', 'exception'],
  in_transit: ['received_at_destination_hub', 'out_for_delivery', 'exception'],
  received_at_destination_hub: ['out_for_delivery', 'exception'],
};

export function AdminLogisticsOpsPanel({ mode }: Props) {
  const [shipments, setShipments] = useState<ShipmentRecord[]>([]);
  const [assignments, setAssignments] = useState<ShipmentAssignmentRecord[]>([]);
  const [partners, setPartners] = useState<EligibleDeliveryPartner[]>([]);
  const [hubs, setHubs] = useState<ActiveHubOption[]>([]);
  const [eventsByShip, setEventsByShip] = useState<Record<string, ShipmentCustodyEvent[]>>({});
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  // Per-shipment dispatch controls
  const [partnerPick, setPartnerPick] = useState<Record<string, string>>({});
  const [typePick, setTypePick] = useState<Record<string, DeliveryAssignmentType>>({});
  const [hubPick, setHubPick] = useState<Record<string, string>>({});
  const [noteByShip, setNoteByShip] = useState<Record<string, string>>({});

  // Per-shipment hub controls
  const [nextPick, setNextPick] = useState<Record<string, ShipmentStatus>>({});
  const [expQty, setExpQty] = useState<Record<string, string>>({});
  const [obsQty, setObsQty] = useState<Record<string, string>>({});

  const load = useCallback(async () => {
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
    const res = await fetchAdminLogisticsQueue(supabase);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to load logistics queue.');
    } else {
      setShipments(res.data.shipments);
      setAssignments(res.data.assignments);
      setPartners(res.data.partners);
      setHubs(res.data.hubs);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function assignPartner(shipmentId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const partnerId = partnerPick[shipmentId] ?? partners[0]?.id;
    if (!partnerId) {
      setError('No eligible active delivery partner available.');
      return;
    }
    setBusyId(shipmentId);
    setError(null);
    setMsg(null);
    const res = await adminAssignDeliveryPartner(
      supabase,
      shipmentId,
      partnerId,
      typePick[shipmentId] ?? 'pickup',
      hubPick[shipmentId] || undefined,
      noteByShip[shipmentId],
    );
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Partner assignment failed.');
      return;
    }
    setMsg(`Assigned partner to shipment (${res.data.assignment_id.slice(0, 8)}).`);
    await load();
  }

  async function runHubTransition(ship: ShipmentRecord) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const options = HUB_NEXT_OPTIONS[ship.status] ?? [];
    const nextStatus = nextPick[ship.id] ?? options[0];
    if (!nextStatus) return;

    const expected = expQty[ship.id]?.trim() ? Number(expQty[ship.id]) : undefined;
    const observed = obsQty[ship.id]?.trim() ? Number(obsQty[ship.id]) : undefined;
    setBusyId(ship.id);
    setError(null);
    setMsg(null);
    const res = await advanceShipmentStatus(supabase, {
      shipmentId: ship.id,
      nextStatus,
      quantityExpected: expected,
      quantityObserved: observed,
      note: noteByShip[ship.id],
      hubId: hubPick[ship.id] || ship.origin_hub_id || undefined,
    });
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Custody transition rejected.');
      return;
    }
    setMsg(`Shipment ${ship.tracking_number} moved ${res.data.from_status} → ${res.data.to_status}.`);
    await load();
    await loadEvents(ship.id);
  }

  async function loadEvents(shipmentId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await fetchShipmentCustodyEvents(supabase, shipmentId);
    if (!res.error && res.data) {
      setEventsByShip((prev) => ({ ...prev, [shipmentId]: res.data ?? [] }));
    }
  }

  const exceptions = shipments.filter((s) => s.status === 'exception' || s.status === 'returned');

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          {mode === 'dispatch' ? (
            <>
              <Truck className="h-4 w-4 text-sky-400" />
              <span>Shipment Dispatch &amp; Partner Assignment ({shipments.length})</span>
            </>
          ) : (
            <>
              <Warehouse className="h-4 w-4 text-emerald-400" />
              <span>Hub Receiving, Inspection &amp; Sorting ({shipments.length})</span>
            </>
          )}
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      {exceptions.length > 0 && (
        <div className="flex items-center gap-2 rounded border border-amber-400/30 bg-amber-500/10 p-2.5 text-amber-100">
          <AlertTriangle className="h-4 w-4 shrink-0" />
          <span>{exceptions.length} shipment(s) currently flagged as exception or returned.</span>
        </div>
      )}

      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}

      {loading ? (
        <div className="text-slate-400">Loading shipments...</div>
      ) : shipments.length === 0 ? (
        <div className="text-slate-400">No shipments in the logistics queue yet.</div>
      ) : (
        <div className="space-y-3">
          {shipments.map((s) => {
            const shipAssigns = assignments.filter((a) => a.shipment_id === s.id);
            const hubOpts = HUB_NEXT_OPTIONS[s.status] ?? [];
            const events = eventsByShip[s.id];
            return (
              <div key={s.id} className="space-y-2.5 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <code className="text-sky-200">{s.tracking_number}</code> · Order{' '}
                    <code className="text-slate-300">{s.order_id.slice(0, 8)}</code> ·{' '}
                    {Number(s.actual_weight_kg).toFixed(2)} kg
                  </div>
                  <div className="flex items-center gap-2">
                    <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                      {s.status}
                    </span>
                    <button
                      type="button"
                      onClick={() => void loadEvents(s.id)}
                      className="text-[10px] text-sky-300 underline"
                    >
                      Custody log
                    </button>
                  </div>
                </div>

                {mode === 'dispatch' ? (
                  <div className="space-y-2">
                    <div className="grid gap-2 sm:grid-cols-4">
                      <select
                        value={partnerPick[s.id] ?? partners[0]?.id ?? ''}
                        onChange={(e) => setPartnerPick((prev) => ({ ...prev, [s.id]: e.target.value }))}
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        {partners.length === 0 ? (
                          <option value="">No active partners</option>
                        ) : (
                          partners.map((p) => (
                            <option key={p.id} value={p.id}>
                              {p.partner_code} ({p.vehicle_type})
                            </option>
                          ))
                        )}
                      </select>
                      <select
                        value={typePick[s.id] ?? 'pickup'}
                        onChange={(e) =>
                          setTypePick((prev) => ({
                            ...prev,
                            [s.id]: e.target.value as DeliveryAssignmentType,
                          }))
                        }
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        <option value="pickup">pickup</option>
                        <option value="hub_transfer">hub_transfer</option>
                        <option value="last_mile">last_mile</option>
                      </select>
                      <select
                        value={hubPick[s.id] ?? ''}
                        onChange={(e) => setHubPick((prev) => ({ ...prev, [s.id]: e.target.value }))}
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        <option value="">No hub</option>
                        {hubs.map((h) => (
                          <option key={h.id} value={h.id}>
                            {h.code} — {h.name}
                          </option>
                        ))}
                      </select>
                      <button
                        type="button"
                        disabled={busyId === s.id || partners.length === 0}
                        onClick={() => void assignPartner(s.id)}
                        className="rounded bg-sky-600 px-2.5 py-1 font-medium text-white hover:bg-sky-500 disabled:opacity-50"
                      >
                        {shipAssigns.length > 0 ? 'Reassign Partner' : 'Assign Partner'}
                      </button>
                    </div>
                    <input
                      placeholder="Assignment / reassignment note (optional)"
                      value={noteByShip[s.id] ?? ''}
                      onChange={(e) => setNoteByShip((prev) => ({ ...prev, [s.id]: e.target.value }))}
                      className="w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                    />
                    {shipAssigns.length > 0 && (
                      <div className="space-y-1 border-t border-white/5 pt-2 text-[11px] text-slate-400">
                        <div className="font-medium text-slate-300">Assignment History:</div>
                        {shipAssigns.map((a) => (
                          <div key={a.id}>
                            {a.assignment_type} · <strong>{a.status}</strong> · Partner{' '}
                            <code>{a.delivery_partner_id.slice(0, 8)}</code> · OTP:{' '}
                            {a.delivery_otp_verified ? 'Verified' : 'Pending'}
                            {a.notes ? ` — ${a.notes}` : ''}
                          </div>
                        ))}
                      </div>
                    )}
                  </div>
                ) : hubOpts.length === 0 ? (
                  <div className="text-[11px] text-slate-400">No further hub transitions from {s.status}.</div>
                ) : (
                  <div className="space-y-2">
                    <div className="grid gap-2 sm:grid-cols-5">
                      <select
                        value={nextPick[s.id] ?? hubOpts[0]}
                        onChange={(e) =>
                          setNextPick((prev) => ({ ...prev, [s.id]: e.target.value as ShipmentStatus }))
                        }
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        {hubOpts.map((st) => (
                          <option key={st} value={st}>
                            {st}
                          </option>
                        ))}
                      </select>
                      <select
                        value={hubPick[s.id] ?? s.origin_hub_id ?? ''}
                        onChange={(e) => setHubPick((prev) => ({ ...prev, [s.id]: e.target.value }))}
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      >
                        <option value="">Hub (optional)</option>
                        {hubs.map((h) => (
                          <option key={h.id} value={h.id}>
                            {h.code} — {h.name}
                          </option>
                        ))}
                      </select>
                      <input
                        type="number"
                        min={0}
                        placeholder="Expected qty"
                        value={expQty[s.id] ?? ''}
                        onChange={(e) => setExpQty((prev) => ({ ...prev, [s.id]: e.target.value }))}
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      />
                      <input
                        type="number"
                        min={0}
                        placeholder="Observed qty"
                        value={obsQty[s.id] ?? ''}
                        onChange={(e) => setObsQty((prev) => ({ ...prev, [s.id]: e.target.value }))}
                        className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      />
                      <button
                        type="button"
                        disabled={busyId === s.id}
                        onClick={() => void runHubTransition(s)}
                        className="rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                      >
                        Record Event
                      </button>
                    </div>
                    <input
                      placeholder="Inspection / dispatch note (min 5 chars mandatory for exception or qty discrepancy)"
                      value={noteByShip[s.id] ?? ''}
                      onChange={(e) => setNoteByShip((prev) => ({ ...prev, [s.id]: e.target.value }))}
                      className="w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                    />
                  </div>
                )}

                {events && (
                  <div className="space-y-1 border-t border-white/5 pt-2 text-[11px] text-slate-300">
                    {events.length === 0 ? (
                      <div className="text-slate-500">No custody events logged yet.</div>
                    ) : (
                      events.map((ev) => (
                        <div key={ev.id}>
                          <span className="text-emerald-300">{ev.from_status ?? 'init'} → {ev.to_status}</span>{' '}
                          ({ev.actor_role})
                          {ev.quantity_expected !== null && ev.quantity_observed !== null
                            ? ` · qty ${ev.quantity_observed}/${ev.quantity_expected}`
                            : ''}
                          {ev.note ? ` · ${ev.note}` : ''}
                        </div>
                      ))
                    )}
                  </div>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

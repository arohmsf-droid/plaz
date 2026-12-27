'use client';

import { useCallback, useEffect, useState } from 'react';
import { AlertTriangle, Printer, RefreshCw, Truck, Warehouse, X } from 'lucide-react';
import {
  adminAssignDeliveryPartner,
  advanceShipmentStatus,
  buildShipmentLabelData,
  createBrowserSupabaseClient,
  encodeCode39Bars,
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

type LogisticsFilter = 'all' | 'inbound' | 'at_hub' | 'outbound' | 'exceptions';

const EXCEPTION_QUICK_REASONS = [
  'Missing items detected during hub inspection',
  'Damaged parcel received at hub',
  'Quantity mismatch between manifest and received count',
] as const;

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
  const [filter, setFilter] = useState<LogisticsFilter>('all');
  const [labelShipment, setLabelShipment] = useState<ShipmentRecord | null>(null);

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
  const inboundCount = shipments.filter((s) => s.status === 'scheduled' || s.status === 'awaiting_seller_dropoff').length;
  const atHubCount = shipments.filter(
    (s) =>
      s.status === 'received_at_origin_hub' ||
      s.status === 'inspected' ||
      s.status === 'consolidated' ||
      s.status === 'received_at_destination_hub',
  ).length;
  const outboundCount = shipments.filter((s) => s.status === 'in_transit' || s.status === 'out_for_delivery').length;

  const filteredShipments = shipments.filter((s) => {
    if (filter === 'inbound') return s.status === 'scheduled' || s.status === 'awaiting_seller_dropoff';
    if (filter === 'at_hub') {
      return (
        s.status === 'received_at_origin_hub' ||
        s.status === 'inspected' ||
        s.status === 'consolidated' ||
        s.status === 'received_at_destination_hub'
      );
    }
    if (filter === 'outbound') return s.status === 'in_transit' || s.status === 'out_for_delivery';
    if (filter === 'exceptions') return s.status === 'exception' || s.status === 'returned';
    return true;
  });

  const filterTabs: Array<{ id: LogisticsFilter; label: string; count: number }> = [
    { id: 'all', label: 'All', count: shipments.length },
    { id: 'inbound', label: 'Inbound', count: inboundCount },
    { id: 'at_hub', label: 'At Hub', count: atHubCount },
    { id: 'outbound', label: 'Outbound', count: outboundCount },
    { id: 'exceptions', label: 'Exceptions', count: exceptions.length },
  ];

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

      <div className="flex flex-wrap gap-1.5">
        {filterTabs.map((tab) => (
          <button
            key={tab.id}
            type="button"
            onClick={() => setFilter(tab.id)}
            className={`rounded-full border px-2.5 py-1 text-[11px] font-medium transition ${
              filter === tab.id
                ? 'border-sky-400/50 bg-sky-500/20 text-sky-100'
                : 'border-white/15 bg-white/5 text-slate-300 hover:bg-white/10'
            }`}
          >
            {tab.label} ({tab.count})
          </button>
        ))}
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
      ) : filteredShipments.length === 0 ? (
        <div className="text-slate-400">
          {shipments.length === 0
            ? 'No shipments in the logistics queue yet.'
            : 'No shipments match the selected filter.'}
        </div>
      ) : (
        <div className="space-y-3">
          {filteredShipments.map((s) => {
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
                      onClick={() => setLabelShipment(s)}
                      className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2 py-0.5 text-[10px] text-slate-200 hover:bg-white/10"
                    >
                      <Printer className="h-3 w-3" /> Label
                    </button>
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
                    <div className="flex flex-wrap items-center gap-1.5 text-[10px]">
                      <span className="text-slate-400">Quick exception:</span>
                      {EXCEPTION_QUICK_REASONS.map((reason) => (
                        <button
                          key={reason}
                          type="button"
                          onClick={() => {
                            setNextPick((prev) => ({ ...prev, [s.id]: 'exception' }));
                            setNoteByShip((prev) => ({ ...prev, [s.id]: reason }));
                          }}
                          className="rounded border border-amber-400/30 bg-amber-500/10 px-2 py-0.5 text-amber-100 hover:bg-amber-500/20"
                        >
                          {reason.split(' ').slice(0, 2).join(' ')}
                        </button>
                      ))}
                    </div>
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

      {labelShipment && (() => {
        const labelRes = buildShipmentLabelData(labelShipment);
        const barcodeRes = encodeCode39Bars(labelShipment.tracking_number, 2, 4);
        if (labelRes.error || !labelRes.data || barcodeRes.error || !barcodeRes.data) {
          return (
            <div className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 p-4">
              <div className="w-full max-w-md rounded-xl border border-rose-400/30 bg-slate-900 p-5 text-xs text-rose-100">
                <div className="mb-3 flex items-center justify-between">
                  <strong>Label Unavailable</strong>
                  <button type="button" onClick={() => setLabelShipment(null)}>
                    <X className="h-4 w-4" />
                  </button>
                </div>
                <p>{labelRes.error ?? barcodeRes.error ?? 'Invalid tracking reference.'}</p>
              </div>
            </div>
          );
        }
        const label = labelRes.data;
        const barcode = barcodeRes.data;
        return (
          <div
            role="dialog"
            aria-modal="true"
            aria-label={`Shipment label for ${label.trackingNumber}`}
            className="fixed inset-0 z-50 flex items-center justify-center bg-black/70 p-4 print:static print:bg-white print:p-0"
          >
            <div className="w-full max-w-lg space-y-4 rounded-xl border border-white/15 bg-white p-6 text-slate-900 shadow-2xl print:shadow-none">
              <div className="flex items-start justify-between gap-2 border-b border-slate-200 pb-3">
                <div>
                  <div className="text-[11px] font-semibold uppercase tracking-wide text-emerald-700">
                    PLAZ Shipment Label · Zero PII
                  </div>
                  <div className="font-mono text-lg font-bold text-slate-900">
                    {label.trackingNumber}
                  </div>
                </div>
                <button
                  type="button"
                  onClick={() => setLabelShipment(null)}
                  className="rounded p-1 text-slate-500 hover:bg-slate-100 print:hidden"
                  aria-label="Close label"
                >
                  <X className="h-4 w-4" />
                </button>
              </div>

              <div className="flex flex-col items-center gap-2 rounded-lg border border-slate-200 bg-slate-50 p-4">
                <svg
                  role="img"
                  aria-label={`Barcode for ${label.trackingNumber}`}
                  viewBox={`0 0 ${barcode.totalWidth} 64`}
                  className="h-16 w-full max-w-md"
                  preserveAspectRatio="none"
                >
                  {barcode.bars.map((bar, idx) => (
                    <rect key={idx} x={bar.x} y={0} width={bar.width} height={64} fill="#0f172a" />
                  ))}
                </svg>
                <div className="font-mono text-[11px] text-slate-600">{label.qrPayload}</div>
              </div>

              <div className="grid grid-cols-2 gap-2 text-xs">
                <div className="rounded border border-slate-200 p-2">
                  <div className="text-[10px] uppercase text-slate-500">Weight</div>
                  <div className="font-semibold">{label.weightKg} kg</div>
                </div>
                <div className="rounded border border-slate-200 p-2">
                  <div className="text-[10px] uppercase text-slate-500">Scope</div>
                  <div className="font-semibold">{label.scope}</div>
                </div>
                <div className="rounded border border-slate-200 p-2">
                  <div className="text-[10px] uppercase text-slate-500">Status</div>
                  <div className="font-semibold">{label.status}</div>
                </div>
                <div className="rounded border border-slate-200 p-2">
                  <div className="text-[10px] uppercase text-slate-500">Hub Routing</div>
                  <div className="font-semibold">{label.hubAssignmentStatus}</div>
                </div>
              </div>

              <div className="flex items-center justify-end gap-2 print:hidden">
                <button
                  type="button"
                  onClick={() => setLabelShipment(null)}
                  className="rounded border border-slate-300 px-3 py-1.5 text-xs font-medium text-slate-700 hover:bg-slate-100"
                >
                  Close
                </button>
                <button
                  type="button"
                  onClick={() => window.print()}
                  className="inline-flex items-center gap-1.5 rounded bg-emerald-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-emerald-500"
                >
                  <Printer className="h-3.5 w-3.5" /> Print Label
                </button>
              </div>
            </div>
          </div>
        );
      })()}
    </div>
  );
}

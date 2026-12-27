'use client';

import { useCallback, useEffect, useState } from 'react';
import { PackageCheck, Printer, RefreshCw, Truck, X } from 'lucide-react';
import {
  buildShipmentLabelData,
  createBrowserSupabaseClient,
  encodeCode39Bars,
  fetchSellerFulfilmentGroups,
  fetchSellerShipmentsByOrderIds,
  isSupabaseConfigured,
  sellerMarkShipmentReady,
  type FulfilmentGroupRow,
  type ShipmentRecord,
} from '@plaz/api';

export function SellerShipmentsPanel() {
  const [groups, setGroups] = useState<FulfilmentGroupRow[]>([]);
  const [shipments, setShipments] = useState<Record<string, ShipmentRecord>>({});
  const [weights, setWeights] = useState<Record<string, string>>({});
  const [notes, setNotes] = useState<Record<string, string>>({});
  const [labelShipment, setLabelShipment] = useState<ShipmentRecord | null>(null);
  const [loading, setLoading] = useState(true);
  const [busyOrderId, setBusyOrderId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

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
    const gRes = await fetchSellerFulfilmentGroups(supabase);
    if (gRes.error) {
      setError(gRes.error);
      setLoading(false);
      return;
    }
    const accepted = (gRes.data ?? []).filter(
      (g) => g.acceptance_status === 'accepted' || g.acceptance_status === 'partially_accepted',
    );
    setGroups(accepted);
    if (accepted.length > 0) {
      const sRes = await fetchSellerShipmentsByOrderIds(
        supabase,
        accepted.map((g) => g.order_id),
      );
      if (sRes.error) {
        setError(sRes.error);
      } else {
        const map: Record<string, ShipmentRecord> = {};
        for (const s of sRes.data ?? []) {
          map[s.order_id] = s;
        }
        setShipments(map);
      }
    } else {
      setShipments({});
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function markReady(orderId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyOrderId(orderId);
    setError(null);
    setMsg(null);
    const rawWeight = (weights[orderId] ?? '').trim();
    const parsedWeight = rawWeight ? Number(rawWeight) : undefined;
    if (parsedWeight !== undefined && (!Number.isFinite(parsedWeight) || parsedWeight <= 0)) {
      setBusyOrderId(null);
      setError('Actual shipment weight must be a positive number (kg).');
      return;
    }
    const res = await sellerMarkShipmentReady(supabase, orderId, parsedWeight, notes[orderId]);
    setBusyOrderId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to mark shipment ready.');
      return;
    }
    setMsg(
      res.data.idempotent
        ? `Shipment ${res.data.tracking_number} is already ready (${res.data.status}).`
        : `Shipment ${res.data.tracking_number} created and marked awaiting seller drop-off.`,
    );
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Truck className="h-4 w-4 text-emerald-400" />
          <span>Shipment Readiness &amp; Pickup Handover ({groups.length})</span>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
      {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}

      {loading ? (
        <div className="text-slate-400">Loading accepted orders &amp; shipments...</div>
      ) : groups.length === 0 ? (
        <div className="text-slate-400">
          No accepted orders awaiting packing yet. Accept an order from the Acceptance Queue first.
        </div>
      ) : (
        <div className="space-y-3">
          {groups.map((g) => {
            const ship = shipments[g.order_id];
            const acceptedUnits = g.items.reduce(
              (sum, it) => sum + Number(it.accepted_quantity ?? it.quantity),
              0,
            );
            return (
              <div key={g.id} className="space-y-2.5 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    Order <code className="text-sky-200">{g.order_id}</code> · Accepted units:{' '}
                    <strong className="text-white">{acceptedUnits}</strong>
                  </div>
                  <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                    {ship ? ship.status : 'not_packed'}
                  </span>
                </div>

                {ship ? (
                  <div className="flex flex-wrap items-center justify-between gap-3 text-[11px] text-emerald-200">
                    <div className="flex flex-wrap items-center gap-3">
                      <span className="inline-flex items-center gap-1">
                        <PackageCheck className="h-3.5 w-3.5" />
                        Tracking: <code className="text-white">{ship.tracking_number}</code>
                      </span>
                      <span>Weight: {Number(ship.actual_weight_kg).toFixed(3)} kg</span>
                      <span>Scope: {ship.scope}</span>
                      <span className="text-slate-300">
                        Hubs: {ship.origin_hub_id ? 'Origin OK' : 'Origin pending'} /{' '}
                        {ship.destination_hub_id ? 'Dest OK' : 'Dest pending'}
                      </span>
                    </div>
                    <button
                      type="button"
                      onClick={() => setLabelShipment(ship)}
                      className="inline-flex items-center gap-1 rounded border border-emerald-400/30 bg-emerald-500/10 px-2.5 py-1 text-[11px] font-medium text-emerald-100 hover:bg-emerald-500/20"
                    >
                      <Printer className="h-3.5 w-3.5" /> Printable Label
                    </button>
                  </div>
                ) : (
                  <div className="flex flex-col gap-2 sm:flex-row">
                    <input
                      type="number"
                      step="0.001"
                      min="0.001"
                      placeholder="Actual weight (kg)"
                      value={weights[g.order_id] ?? ''}
                      onChange={(e) => setWeights((prev) => ({ ...prev, [g.order_id]: e.target.value }))}
                      className="w-40 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                    />
                    <input
                      placeholder="Packing note (optional)"
                      value={notes[g.order_id] ?? ''}
                      onChange={(e) => setNotes((prev) => ({ ...prev, [g.order_id]: e.target.value }))}
                      className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                    />
                    <button
                      type="button"
                      disabled={busyOrderId === g.order_id}
                      onClick={() => void markReady(g.order_id)}
                      className="rounded bg-emerald-600 px-3 py-1.5 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                    >
                      {busyOrderId === g.order_id ? 'Saving...' : 'Mark Shipment Ready'}
                    </button>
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

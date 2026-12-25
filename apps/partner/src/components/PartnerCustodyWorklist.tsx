'use client';

import { useCallback, useEffect, useState } from 'react';
import { Camera, CheckCircle2, MapPin, RefreshCw, ShieldAlert, Truck } from 'lucide-react';
import {
  mediaPathBuilders,
  mediaUploadLimitMap,
  validateFileSizeAndType,
} from '@plaz/validation';
import {
  advanceShipmentStatus,
  createBrowserSupabaseClient,
  fetchDeliveryAuthorisations,
  fetchPartnerActiveWorklist,
  isSupabaseConfigured,
  submitDeliveryPod,
  updatePartnerAssignmentStatus,
  uploadMediaWithRetry,
  type ActiveHubOption,
  type CustomerDeliveryAuthorisation,
  type ShipmentAssignmentRecord,
  type ShipmentRecord,
  type ShipmentStatus,
} from '@plaz/api';

const PARTNER_NEXT_SHIPMENT_STATUS: Partial<Record<ShipmentStatus, ShipmentStatus[]>> = {
  awaiting_seller_dropoff: ['received_at_origin_hub', 'exception'],
  received_at_origin_hub: ['inspected', 'exception'],
  inspected: ['consolidated', 'in_transit', 'out_for_delivery', 'exception'],
  consolidated: ['in_transit', 'exception'],
  in_transit: ['received_at_destination_hub', 'out_for_delivery', 'exception'],
  received_at_destination_hub: ['out_for_delivery', 'exception'],
  out_for_delivery: ['exception', 'returned'],
};

interface UploadedPodEvidence {
  evidenceId: string;
  scanStatus: string;
}

export function PartnerCustodyWorklist() {
  const [assignments, setAssignments] = useState<ShipmentAssignmentRecord[]>([]);
  const [shipments, setShipments] = useState<Record<string, ShipmentRecord>>({});
  const [authByOrder, setAuthByOrder] = useState<Record<string, CustomerDeliveryAuthorisation>>({});
  const [hubs, setHubs] = useState<ActiveHubOption[]>([]);
  const [partnerStatus, setPartnerStatus] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [nextByShip, setNextByShip] = useState<Record<string, ShipmentStatus>>({});
  const [hubByShip, setHubByShip] = useState<Record<string, string>>({});
  const [noteByAssign, setNoteByAssign] = useState<Record<string, string>>({});

  // Direct POD photo upload & GPS state (strictly bound per shipment + assignment)
  const [uploadedByShip, setUploadedByShip] = useState<Record<string, UploadedPodEvidence>>({});
  const [uploadProgress, setUploadProgress] = useState<Record<string, number>>({});
  const [latByShip, setLatByShip] = useState<Record<string, string>>({});
  const [lngByShip, setLngByShip] = useState<Record<string, string>>({});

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
    const { data: userData } = await supabase.auth.getUser();
    if (userData.user) {
      const { data: partnerRow } = await supabase
        .from('delivery_partners')
        .select('status')
        .eq('user_id', userData.user.id)
        .maybeSingle();
      setPartnerStatus((partnerRow as { status?: string } | null)?.status ?? null);
    } else {
      setPartnerStatus(null);
    }
    const res = await fetchPartnerActiveWorklist(supabase);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to load partner worklist.');
    } else {
      setAssignments(res.data.assignments);
      setHubs(res.data.hubs);
      const map: Record<string, ShipmentRecord> = {};
      for (const s of res.data.shipments) {
        map[s.id] = s;
      }
      setShipments(map);
      const orderIds = Array.from(new Set(res.data.shipments.map((s) => s.order_id)));
      if (orderIds.length > 0) {
        const aRes = await fetchDeliveryAuthorisations(supabase, orderIds);
        if (!aRes.error && aRes.data) {
          const aMap: Record<string, CustomerDeliveryAuthorisation> = {};
          for (const a of aRes.data) aMap[a.order_id] = a;
          setAuthByOrder(aMap);
        }
      }
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  function captureGps(shipmentId: string) {
    if (typeof navigator === 'undefined' || !navigator.geolocation) {
      setError('Geolocation is unavailable in this browser.');
      return;
    }
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        setLatByShip((prev) => ({ ...prev, [shipmentId]: pos.coords.latitude.toFixed(6) }));
        setLngByShip((prev) => ({ ...prev, [shipmentId]: pos.coords.longitude.toFixed(6) }));
      },
      (err) => setError(`GPS error: ${err.message}`),
      { enableHighAccuracy: true, timeout: 10000 },
    );
  }

  async function uploadPodPhoto(a: ShipmentAssignmentRecord, ship: ShipmentRecord, file: File | null) {
    if (!file) return;
    const check = validateFileSizeAndType({
      fileName: file.name,
      mimeType: file.type,
      sizeBytes: file.size,
      maxBytes: mediaUploadLimitMap['order-evidence'],
      allowPdf: false,
    });
    if (!check.ok) {
      setError(check.error);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const {
      data: { user },
    } = await supabase.auth.getUser();
    if (!user) {
      setError('Sign in required before uploading delivery photograph.');
      return;
    }

    const evId = crypto.randomUUID();
    const path = mediaPathBuilders.orderEvidence(ship.order_id, 'delivery_pod', evId, check.ext);
    setBusyId(ship.id);
    setError(null);
    setMsg(null);
    const res = await uploadMediaWithRetry({
      supabase,
      bucket: 'order-evidence',
      path,
      file,
      contentType: file.type,
      onProgress: (p) => setUploadProgress((prev) => ({ ...prev, [ship.id]: p })),
      commitMetadata: async (checksumHex) =>
        await supabase.from('order_evidence').insert({
          id: evId,
          order_id: ship.order_id,
          shipment_id: ship.id,
          assignment_id: a.id,
          stage: 'delivery_pod',
          bucket_name: 'order-evidence',
          storage_path: path,
          mime_type: file.type,
          file_size_bytes: file.size,
          sha256_checksum: checksumHex,
          notes: noteByAssign[a.id]?.trim() || null,
          uploaded_by: user.id,
        }),
    });
    setBusyId(null);
    if (!res.ok) {
      setError(res.error ?? 'Delivery photo upload failed.');
      return;
    }
    const scanStatus = res.scanStatus ?? 'pending';
    setUploadedByShip((prev) => ({ ...prev, [ship.id]: { evidenceId: evId, scanStatus } }));
    setMsg(
      scanStatus === 'clean'
        ? 'Delivery photo uploaded and verified clean. You may submit POD now.'
        : `Delivery photo uploaded (scan status: ${scanStatus}). POD submission requires a clean scan.`,
    );
  }

  async function advanceAssignment(
    a: ShipmentAssignmentRecord,
    nextStatus: 'accepted' | 'picked_up' | 'in_transit' | 'failed',
  ) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(a.id);
    setError(null);
    setMsg(null);
    const res = await updatePartnerAssignmentStatus(supabase, a.id, nextStatus, noteByAssign[a.id]);
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to update assignment.');
      return;
    }
    setMsg(`Assignment moved to ${res.data.status}.`);
    await load();
  }

  async function advanceShipment(a: ShipmentAssignmentRecord, ship: ShipmentRecord) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const opts = PARTNER_NEXT_SHIPMENT_STATUS[ship.status] ?? [];
    const nextStatus = nextByShip[ship.id] ?? opts[0];
    if (!nextStatus) return;

    setBusyId(ship.id);
    setError(null);
    setMsg(null);
    const res = await advanceShipmentStatus(supabase, {
      shipmentId: ship.id,
      nextStatus,
      note: noteByAssign[a.id],
      hubId: hubByShip[ship.id] || a.hub_id || undefined,
    });
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Shipment transition rejected.');
      return;
    }
    setMsg(`Shipment ${ship.tracking_number} moved ${res.data.from_status} → ${res.data.to_status}.`);
    await load();
  }

  async function completePod(a: ShipmentAssignmentRecord, ship: ShipmentRecord) {
    const uploaded = uploadedByShip[ship.id];
    if (!uploaded || uploaded.scanStatus !== 'clean') {
      setError('Upload a delivery photograph and wait for a clean malware scan before submitting POD.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const lat = Number(latByShip[ship.id]);
    const lng = Number(lngByShip[ship.id]);
    setBusyId(ship.id);
    setError(null);
    setMsg(null);
    const res = await submitDeliveryPod(supabase, {
      shipmentId: ship.id,
      evidenceId: uploaded.evidenceId,
      gpsLatitude: lat,
      gpsLongitude: lng,
      deliveryNote: noteByAssign[a.id],
    });
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Drop-and-Go POD submission failed.');
      return;
    }
    setMsg(`Delivery completed via Drop-and-Go POD (${res.data.pod_record_id.slice(0, 8)}). Continue to next delivery.`);
    await load();
  }

  const isPartnerActive = partnerStatus === 'active';

  return (
    <div className="mt-5 space-y-4 text-xs">
      {!loading && !isPartnerActive && (
        <div className="flex items-start gap-2 rounded border border-amber-400/40 bg-amber-500/15 p-3 text-amber-100">
          <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-300" />
          <span>
            Operational actions are locked because your delivery partner account is{' '}
            <strong>{partnerStatus ?? 'not active'}</strong>. Only approved active partners can accept
            assignments, update custody, or submit POD.
          </span>
        </div>
      )}
      <div className="rounded border border-amber-400/30 bg-amber-500/10 p-3 text-amber-100">
        If the customer is unavailable, leave the parcel at the authorised drop location, call once
        to inform them, and continue to the next delivery. Do not wait. If the location is unsafe,
        record an <strong>exception</strong> instead of marking delivered.
      </div>

      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Truck className="h-4 w-4 text-amber-300" />
          <span>Assigned Shipments &amp; Drop-and-Go POD ({assignments.length})</span>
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
        <div className="text-slate-400">Loading assigned shipments...</div>
      ) : assignments.length === 0 ? (
        <div className="text-slate-400">No assignments linked to your partner account yet.</div>
      ) : (
        <div className="space-y-3">
          {assignments.map((a) => {
            const ship = shipments[a.shipment_id];
            const auth = ship ? authByOrder[ship.order_id] : undefined;
            const uploaded = ship ? uploadedByShip[ship.id] : undefined;
            const progress = ship ? (uploadProgress[ship.id] ?? 0) : 0;
            const isActive =
              a.status === 'assigned' ||
              a.status === 'accepted' ||
              a.status === 'picked_up' ||
              a.status === 'in_transit';
            const shipOpts = ship ? (PARTNER_NEXT_SHIPMENT_STATUS[ship.status] ?? []) : [];
            const canSubmitPod =
              ship &&
              (ship.status === 'in_transit' ||
                ship.status === 'received_at_destination_hub' ||
                ship.status === 'out_for_delivery');

            return (
              <div key={a.id} className="space-y-2.5 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <strong className="text-white">{a.assignment_type}</strong> · Assignment{' '}
                    <span className="rounded bg-white/10 px-1.5 py-0.5 text-[10px] text-slate-200">
                      {a.status}
                    </span>
                    {ship && (
                      <>
                        {' '}
                        · <code className="text-sky-200">{ship.tracking_number}</code> ({ship.status})
                      </>
                    )}
                  </div>
                  <span
                    className={
                      auth
                        ? 'inline-flex items-center gap-1 text-[11px] text-emerald-300'
                        : 'inline-flex items-center gap-1 text-[11px] text-amber-200'
                    }
                  >
                    {auth ? (
                      <>
                        <CheckCircle2 className="h-3.5 w-3.5" /> Drop-and-Go Authorised
                      </>
                    ) : (
                      <>
                        <ShieldAlert className="h-3.5 w-3.5" /> Authorisation Missing
                      </>
                    )}
                  </span>
                </div>

                {auth && (
                  <div className="flex items-start gap-1.5 rounded border border-emerald-400/20 bg-emerald-500/10 p-2 text-[11px] text-emerald-100">
                    <MapPin className="mt-0.5 h-3.5 w-3.5 shrink-0" />
                    <div>
                      <strong>Authorised Drop Location (read-only):</strong> {auth.drop_location}
                      {auth.drop_instructions ? ` — ${auth.drop_instructions}` : ''}
                    </div>
                  </div>
                )}

                {isActive && (
                  <>
                    <div className="flex flex-wrap gap-2">
                      {a.status === 'assigned' && (
                        <button
                          type="button"
                          disabled={busyId === a.id || !isPartnerActive}
                          onClick={() => void advanceAssignment(a, 'accepted')}
                          className="rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-50"
                        >
                          Accept Assignment
                        </button>
                      )}
                      {a.status === 'accepted' && (
                        <button
                          type="button"
                          disabled={busyId === a.id || !isPartnerActive}
                          onClick={() => void advanceAssignment(a, 'picked_up')}
                          className="rounded bg-sky-600 px-2.5 py-1 font-medium text-white hover:bg-sky-500 disabled:cursor-not-allowed disabled:opacity-50"
                        >
                          Confirm Pickup
                        </button>
                      )}
                      {a.status === 'picked_up' && (
                        <button
                          type="button"
                          disabled={busyId === a.id || !isPartnerActive}
                          onClick={() => void advanceAssignment(a, 'in_transit')}
                          className="rounded bg-amber-600 px-2.5 py-1 font-medium text-white hover:bg-amber-500 disabled:cursor-not-allowed disabled:opacity-50"
                        >
                          Mark In Transit
                        </button>
                      )}
                    </div>

                    <input
                      placeholder="Delivery / exception note (min 5 chars required for exception or returned)"
                      value={noteByAssign[a.id] ?? ''}
                      onChange={(e) => setNoteByAssign((prev) => ({ ...prev, [a.id]: e.target.value }))}
                      className="w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                    />

                    {canSubmitPod && ship && (
                      <div className="space-y-2 rounded border border-sky-400/20 bg-sky-500/5 p-3">
                        <div className="flex items-center gap-1.5 font-semibold text-white">
                          <Camera className="h-3.5 w-3.5 text-sky-300" />
                          <span>Capture Photo &amp; Complete Drop-and-Go POD</span>
                        </div>
                        <div className="grid gap-2 sm:grid-cols-4">
                          <input
                            type="file"
                            accept="image/jpeg,image/png,image/webp"
                            capture="environment"
                            disabled={busyId === ship.id || !isPartnerActive}
                            onChange={(e) => void uploadPodPhoto(a, ship, e.target.files?.[0] ?? null)}
                            className="text-slate-300 sm:col-span-2"
                          />
                          <input
                            placeholder="GPS latitude"
                            value={latByShip[ship.id] ?? ''}
                            onChange={(e) =>
                              setLatByShip((prev) => ({ ...prev, [ship.id]: e.target.value }))
                            }
                            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                          />
                          <input
                            placeholder="GPS longitude"
                            value={lngByShip[ship.id] ?? ''}
                            onChange={(e) =>
                              setLngByShip((prev) => ({ ...prev, [ship.id]: e.target.value }))
                            }
                            className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                          />
                        </div>
                        <div className="text-[11px] text-slate-300">
                          {uploaded ? (
                            <span
                              className={
                                uploaded.scanStatus === 'clean' ? 'text-emerald-300' : 'text-amber-200'
                              }
                            >
                              Uploaded photo scan status: <strong>{uploaded.scanStatus}</strong>
                            </span>
                          ) : progress > 0 && progress < 100 ? (
                            <span>Uploading photo: {progress}%</span>
                          ) : (
                            <span>JPEG, PNG, or WebP only. Stored in private bucket order-evidence.</span>
                          )}
                        </div>
                        <div className="flex flex-wrap gap-2">
                          <button
                            type="button"
                            onClick={() => captureGps(ship.id)}
                            className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
                          >
                            Use Current GPS
                          </button>
                          <button
                            type="button"
                            disabled={
                              busyId === ship.id ||
                              !isPartnerActive ||
                              !auth ||
                              !uploaded ||
                              uploaded.scanStatus !== 'clean'
                            }
                            onClick={() => void completePod(a, ship)}
                            className="rounded bg-emerald-600 px-3 py-1 font-medium text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-50"
                          >
                            Submit POD &amp; Complete Delivery
                          </button>
                        </div>
                      </div>
                    )}

                    {ship && shipOpts.length > 0 && (
                      <div className="grid gap-2 sm:grid-cols-3">
                        <select
                          value={nextByShip[ship.id] ?? shipOpts[0]}
                          onChange={(e) =>
                            setNextByShip((prev) => ({
                              ...prev,
                              [ship.id]: e.target.value as ShipmentStatus,
                            }))
                          }
                          className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                        >
                          {shipOpts.map((st) => (
                            <option key={st} value={st}>
                              {st}
                            </option>
                          ))}
                        </select>
                        <select
                          value={hubByShip[ship.id] ?? a.hub_id ?? ''}
                          onChange={(e) => setHubByShip((prev) => ({ ...prev, [ship.id]: e.target.value }))}
                          className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                        >
                          <option value="">Hub (optional)</option>
                          {hubs.map((h) => (
                            <option key={h.id} value={h.id}>
                              {h.code} — {h.name}
                            </option>
                          ))}
                        </select>
                        <button
                          type="button"
                          disabled={busyId === ship.id || !isPartnerActive}
                          onClick={() => void advanceShipment(a, ship)}
                          className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:cursor-not-allowed disabled:opacity-50"
                        >
                          Record Custody / Exception
                        </button>
                      </div>
                    )}
                  </>
                )}
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

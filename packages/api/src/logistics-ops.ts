import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';
import { validateIdempotencyKeyInput } from './partner-kyc';

export type ShipmentStatus =
  | 'scheduled'
  | 'awaiting_seller_dropoff'
  | 'received_at_origin_hub'
  | 'inspected'
  | 'consolidated'
  | 'in_transit'
  | 'received_at_destination_hub'
  | 'out_for_delivery'
  | 'delivered'
  | 'exception'
  | 'returned';

export type DeliveryAssignmentType = 'pickup' | 'hub_transfer' | 'last_mile';

export type DeliveryAssignmentStatus =
  | 'assigned'
  | 'accepted'
  | 'picked_up'
  | 'in_transit'
  | 'completed'
  | 'failed'
  | 'cancelled';

export interface ShipmentRecord {
  id: string;
  tracking_number: string;
  order_id: string;
  seller_id: string;
  origin_hub_id: string | null;
  destination_hub_id: string | null;
  scope: string;
  status: ShipmentStatus;
  actual_weight_kg: number;
  origin_received_at: string | null;
  destination_received_at: string | null;
  delivered_at: string | null;
  created_at: string;
}

export interface ShipmentAssignmentRecord {
  id: string;
  shipment_id: string;
  delivery_partner_id: string;
  assignment_type: DeliveryAssignmentType;
  hub_id: string | null;
  status: DeliveryAssignmentStatus;
  delivery_otp_verified: boolean;
  notes: string | null;
  created_at: string;
  completed_at: string | null;
}

export interface ShipmentCustodyEvent {
  id: string;
  shipment_id: string;
  assignment_id: string | null;
  hub_id: string | null;
  actor_role: string;
  from_status: ShipmentStatus | null;
  to_status: ShipmentStatus;
  quantity_expected: number | null;
  quantity_observed: number | null;
  note: string | null;
  created_at: string;
}

export interface EligibleDeliveryPartner {
  id: string;
  partner_code: string;
  vehicle_type: string;
  status: string;
  is_available: boolean;
}

export interface ActiveHubOption {
  id: string;
  code: string;
  name: string;
  city: string;
  state: string;
}

export async function fetchShipmentCustodyEvents(
  supabase: SupabaseClient,
  shipmentId: string,
): Promise<ApiResult<ShipmentCustodyEvent[]>> {
  const { data, error } = await supabase
    .from('shipment_custody_events')
    .select('id, shipment_id, assignment_id, hub_id, actor_role, from_status, to_status, quantity_expected, quantity_observed, note, created_at')
    .eq('shipment_id', shipmentId)
    .order('created_at', { ascending: true });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as ShipmentCustodyEvent[], error: null };
}

export async function fetchSellerShipmentsByOrderIds(
  supabase: SupabaseClient,
  orderIds: string[],
): Promise<ApiResult<ShipmentRecord[]>> {
  if (orderIds.length === 0) return { data: [], error: null };
  const { data, error } = await supabase
    .from('logistics_shipments')
    .select('id, tracking_number, order_id, seller_id, origin_hub_id, destination_hub_id, scope, status, actual_weight_kg, origin_received_at, destination_received_at, delivered_at, created_at')
    .in('order_id', orderIds)
    .order('created_at', { ascending: false });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as ShipmentRecord[], error: null };
}

export async function fetchAdminLogisticsQueue(
  supabase: SupabaseClient,
): Promise<
  ApiResult<{
    shipments: ShipmentRecord[];
    assignments: ShipmentAssignmentRecord[];
    partners: EligibleDeliveryPartner[];
    hubs: ActiveHubOption[];
  }>
> {
  const [shipRes, assignRes, partRes, hubRes] = await Promise.all([
    supabase
      .from('logistics_shipments')
      .select('id, tracking_number, order_id, seller_id, origin_hub_id, destination_hub_id, scope, status, actual_weight_kg, origin_received_at, destination_received_at, delivered_at, created_at')
      .order('created_at', { ascending: false })
      .limit(100),
    supabase
      .from('delivery_assignments')
      .select('id, shipment_id, delivery_partner_id, assignment_type, hub_id, status, delivery_otp_verified, notes, created_at, completed_at')
      .order('created_at', { ascending: false })
      .limit(200),
    supabase
      .from('delivery_partners')
      .select('id, partner_code, vehicle_type, status, is_available')
      .eq('status', 'active')
      .eq('is_available', true)
      .order('partner_code', { ascending: true }),
    supabase
      .from('collection_hubs')
      .select('id, code, name, city, state')
      .eq('is_active', true)
      .order('code', { ascending: true }),
  ]);

  const firstErr = shipRes.error ?? assignRes.error ?? partRes.error ?? hubRes.error;
  if (firstErr) return { data: null, error: firstErr.message };

  return {
    data: {
      shipments: (shipRes.data ?? []) as ShipmentRecord[],
      assignments: (assignRes.data ?? []) as ShipmentAssignmentRecord[],
      partners: (partRes.data ?? []) as EligibleDeliveryPartner[],
      hubs: (hubRes.data ?? []) as ActiveHubOption[],
    },
    error: null,
  };
}

export async function fetchPartnerActiveWorklist(
  supabase: SupabaseClient,
): Promise<
  ApiResult<{
    assignments: ShipmentAssignmentRecord[];
    shipments: ShipmentRecord[];
    hubs: ActiveHubOption[];
  }>
> {
  const [assignRes, shipRes, hubRes] = await Promise.all([
    supabase
      .from('delivery_assignments')
      .select('id, shipment_id, delivery_partner_id, assignment_type, hub_id, status, delivery_otp_verified, notes, created_at, completed_at')
      .order('created_at', { ascending: false })
      .limit(100),
    supabase
      .from('logistics_shipments')
      .select('id, tracking_number, order_id, seller_id, origin_hub_id, destination_hub_id, scope, status, actual_weight_kg, origin_received_at, destination_received_at, delivered_at, created_at')
      .order('created_at', { ascending: false })
      .limit(100),
    supabase
      .from('collection_hubs')
      .select('id, code, name, city, state')
      .eq('is_active', true)
      .order('code', { ascending: true }),
  ]);

  const firstErr = assignRes.error ?? shipRes.error ?? hubRes.error;
  if (firstErr) return { data: null, error: firstErr.message };

  return {
    data: {
      assignments: (assignRes.data ?? []) as ShipmentAssignmentRecord[],
      shipments: (shipRes.data ?? []) as ShipmentRecord[],
      hubs: (hubRes.data ?? []) as ActiveHubOption[],
    },
    error: null,
  };
}

/**
 * Advances a partner's own assignment through safe non-terminal statuses.
 * Strictly blocks setting `completed` or mutating `delivery_otp_verified` from client code.
 */
export async function updatePartnerAssignmentStatus(
  supabase: SupabaseClient,
  assignmentId: string,
  nextStatus: 'accepted' | 'picked_up' | 'in_transit' | 'failed',
  note?: string,
): Promise<ApiResult<{ id: string; status: DeliveryAssignmentStatus }>> {
  const { data, error } = await supabase
    .from('delivery_assignments')
    .update({
      status: nextStatus,
      notes: note?.trim() || null,
    })
    .eq('id', assignmentId)
    .select('id, status')
    .single();
  if (error) return { data: null, error: error.message };
  return { data: data as { id: string; status: DeliveryAssignmentStatus }, error: null };
}

export async function sellerMarkShipmentReady(
  supabase: SupabaseClient,
  orderId: string,
  actualWeightKg?: number,
  note?: string,
): Promise<ApiResult<{ ok: boolean; idempotent: boolean; shipment_id: string; tracking_number: string; status: ShipmentStatus }>> {
  const { data, error } = await supabase.rpc('seller_mark_shipment_ready', {
    p_order_id: orderId,
    p_actual_weight_kg: actualWeightKg ?? null,
    p_note: note?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; idempotent: boolean; shipment_id: string; tracking_number: string; status: ShipmentStatus },
    error: null,
  };
}

export async function adminAssignDeliveryPartner(
  supabase: SupabaseClient,
  shipmentId: string,
  partnerId: string,
  assignmentType: DeliveryAssignmentType,
  hubId?: string,
  notes?: string,
): Promise<ApiResult<{ ok: boolean; assignment_id: string; shipment_id: string; delivery_partner_id: string }>> {
  const { data, error } = await supabase.rpc('admin_assign_delivery_partner', {
    p_shipment_id: shipmentId,
    p_partner_id: partnerId,
    p_assignment_type: assignmentType,
    p_hub_id: hubId || null,
    p_notes: notes?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; assignment_id: string; shipment_id: string; delivery_partner_id: string },
    error: null,
  };
}

export async function advanceShipmentStatus(
  supabase: SupabaseClient,
  input: {
    shipmentId: string;
    nextStatus: ShipmentStatus;
    quantityExpected?: number;
    quantityObserved?: number;
    note?: string;
    hubId?: string;
  },
): Promise<ApiResult<{ ok: boolean; shipment_id: string; from_status: ShipmentStatus; to_status: ShipmentStatus; actor_role: string }>> {
  const trimmed = (input.note ?? '').trim();
  if ((input.nextStatus === 'exception' || input.nextStatus === 'returned') && trimmed.length < 5) {
    return { data: null, error: 'Reason (min 5 characters) is mandatory for exception or returned status.' };
  }
  if (
    input.quantityExpected !== undefined &&
    input.quantityObserved !== undefined &&
    input.quantityExpected !== input.quantityObserved &&
    trimmed.length < 5
  ) {
    return { data: null, error: 'Discrepancy note (min 5 characters) is mandatory when quantities differ.' };
  }
  const { data, error } = await supabase.rpc('advance_shipment_status', {
    p_shipment_id: input.shipmentId,
    p_next_status: input.nextStatus,
    p_quantity_expected: input.quantityExpected ?? null,
    p_quantity_observed: input.quantityObserved ?? null,
    p_note: trimmed || null,
    p_hub_id: input.hubId || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; shipment_id: string; from_status: ShipmentStatus; to_status: ShipmentStatus; actor_role: string },
    error: null,
  };
}

export type PartnerReviewAction = 'approve' | 'reject' | 'more_info' | 'suspend' | 'reactivate';

export async function partnerSetAvailability(
  supabase: SupabaseClient,
  isAvailable: boolean,
): Promise<ApiResult<{ ok: boolean; partner_id: string; status: string; is_available: boolean }>> {
  const { data, error } = await supabase.rpc('partner_set_availability', {
    p_is_available: isAvailable,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; partner_id: string; status: string; is_available: boolean },
    error: null,
  };
}

export async function reviewDeliveryPartner(
  supabase: SupabaseClient,
  input: {
    partnerId: string;
    action: PartnerReviewAction;
    note?: string;
    homeHubId?: string;
    idempotencyKey?: string;
  },
): Promise<
  ApiResult<{
    ok: boolean;
    partner_id: string;
    action: PartnerReviewAction;
    status: string;
    is_available: boolean;
    home_hub_id: string | null;
    review_note: string | null;
    replayed?: boolean;
  }>
> {
  const trimmed = (input.note ?? '').trim();
  if (['reject', 'more_info', 'suspend'].includes(input.action) && trimmed.length < 5) {
    return {
      data: null,
      error: `Review note (min 5 characters) is mandatory for ${input.action}.`,
    };
  }
  const keyCheck = validateIdempotencyKeyInput(input.idempotencyKey);
  if (!keyCheck.ok) {
    return { data: null, error: keyCheck.error };
  }
  const params: Record<string, unknown> = {
    p_partner_id: input.partnerId,
    p_action: input.action,
    p_note: trimmed || null,
    p_home_hub_id: input.homeHubId || null,
  };
  if (keyCheck.key !== undefined) {
    params.p_idempotency_key = keyCheck.key;
  }
  const { data, error } = await supabase.rpc('review_delivery_partner', params);
  if (error) return { data: null, error: error.message };
  return {
    data: data as {
      ok: boolean;
      partner_id: string;
      action: PartnerReviewAction;
      status: string;
      is_available: boolean;
      home_hub_id: string | null;
      review_note: string | null;
      replayed?: boolean;
    },
    error: null,
  };
}

// =============================================================================
// F12.44 — Shipment QR / Barcode Payload & Safe Label Helpers (Zero PII)
// =============================================================================

export const SHIPMENT_TRACKING_NUMBER_REGEX = /^TRK-[A-Z0-9-]{4,32}$/;

export function normalizeShipmentTrackingNumber(raw: string): string {
  return (raw ?? '').trim().toUpperCase().replace(/\s+/g, '');
}

/**
 * Generates the canonical PLAZ shipment QR payload containing ONLY the secure
 * shipment tracking reference (never customer name, phone, email, address, or OTP).
 */
export function buildShipmentQrPayload(trackingNumber: string): ApiResult<string> {
  const normalized = normalizeShipmentTrackingNumber(trackingNumber);
  if (!SHIPMENT_TRACKING_NUMBER_REGEX.test(normalized)) {
    return {
      data: null,
      error: `Invalid tracking number format: "${normalized.slice(0, 32)}". Expected TRK-XXXX.`,
    };
  }
  return { data: `plaz://track/${normalized}`, error: null };
}

/**
 * Parses and validates a scanned shipment QR code or barcode payload.
 * Accepts plain `TRK-...` strings or `plaz://track/TRK-...` / `https://.../TRK-...` URIs.
 */
export function parseShipmentQrPayload(
  raw: string,
): { ok: true; trackingNumber: string } | { ok: false; error: string } {
  const trimmed = (raw ?? '').trim();
  if (!trimmed) {
    return { ok: false, error: 'Empty barcode or QR payload.' };
  }
  let candidate = trimmed;
  if (/^(https?:\/\/|plaz:\/\/)/i.test(trimmed)) {
    const withoutQuery = trimmed.split(/[?#]/)[0] ?? '';
    const parts = withoutQuery.split('/').filter(Boolean);
    candidate = parts[parts.length - 1] ?? '';
  }
  const normalized = normalizeShipmentTrackingNumber(candidate);
  if (!SHIPMENT_TRACKING_NUMBER_REGEX.test(normalized)) {
    return {
      ok: false,
      error: `Invalid PLAZ tracking reference: "${normalized.slice(0, 32)}". Expected TRK-XXXX format.`,
    };
  }
  return { ok: true, trackingNumber: normalized };
}

export type HubAssignmentStatus = 'assigned' | 'origin_only' | 'destination_only' | 'unassigned';

export function getHubAssignmentStatus(
  originHubId: string | null | undefined,
  destinationHubId: string | null | undefined,
): HubAssignmentStatus {
  const hasOrigin = Boolean(originHubId);
  const hasDest = Boolean(destinationHubId);
  if (hasOrigin && hasDest) return 'assigned';
  if (hasOrigin) return 'origin_only';
  if (hasDest) return 'destination_only';
  return 'unassigned';
}

export interface ShipmentLabelData {
  trackingNumber: string;
  qrPayload: string;
  scope: string;
  weightKg: string;
  status: ShipmentStatus;
  originHubId: string | null;
  destinationHubId: string | null;
  hubAssignmentStatus: HubAssignmentStatus;
}

/**
 * Constructs printable shipment label metadata containing zero customer PII.
 */
export function buildShipmentLabelData(
  shipment: Pick<
    ShipmentRecord,
    'tracking_number' | 'scope' | 'actual_weight_kg' | 'status' | 'origin_hub_id' | 'destination_hub_id'
  >,
): ApiResult<ShipmentLabelData> {
  const qrRes = buildShipmentQrPayload(shipment.tracking_number);
  if (qrRes.error || !qrRes.data) {
    return { data: null, error: qrRes.error ?? 'Unable to generate shipment QR payload.' };
  }
  const trackingNumber = normalizeShipmentTrackingNumber(shipment.tracking_number);
  return {
    data: {
      trackingNumber,
      qrPayload: qrRes.data,
      scope: shipment.scope,
      weightKg: Number(shipment.actual_weight_kg).toFixed(3),
      status: shipment.status,
      originHubId: shipment.origin_hub_id ?? null,
      destinationHubId: shipment.destination_hub_id ?? null,
      hubAssignmentStatus: getHubAssignmentStatus(shipment.origin_hub_id, shipment.destination_hub_id),
    },
    error: null,
  };
}

// ISO/IEC 16388 Code 39 patterns (n=narrow, w=wide; alternating bar/space starting with bar)
const CODE39_PATTERNS: Record<string, string> = {
  '0': 'nnnwwnwnn', '1': 'wnnwnnnnw', '2': 'nnwwnnnnw', '3': 'wnwwnnnnn',
  '4': 'nnnwwnnnw', '5': 'wnnwwnnnn', '6': 'nnwwwnnnn', '7': 'nnnwnnwnw',
  '8': 'wnnwnnwnn', '9': 'nnwwnnwnn',
  A: 'wnnnnwnnw', B: 'nnwnnwnnw', C: 'wnwnnwnnn', D: 'nnnnwwnnw',
  E: 'wnnnwwnnn', F: 'nnwnwwnnn', G: 'nnnnnwwnw', H: 'wnnnnwwnn',
  I: 'nnwnnwwnn', J: 'nnnnwwwnn', K: 'wnnnnnnww', L: 'nnwnnnnww',
  M: 'wnwnnnnwn', N: 'nnnnwnnww', O: 'wnnnwnnwn', P: 'nnwnwnnwn',
  Q: 'nnnnnnwww', R: 'wnnnnnwwn', S: 'nnwnnnwwn', T: 'nnnnwnwwn',
  U: 'wwnnnnnnw', V: 'nwwnnnnnw', W: 'wwwnnnnnn', X: 'nwnnwnnnw',
  Y: 'wwnnwnnnn', Z: 'nwwnwnnnn',
  '-': 'nwnnnnwnw', '.': 'wwnnnnwnn', ' ': 'nwwnnnwnn', '*': 'nwnnwnwnn',
  '$': 'nwnwnwnnn', '/': 'nwnwnnnwn', '+': 'nwnnnwnwn', '%': 'nnnwnwnwn',
};

export interface Code39Bar {
  x: number;
  width: number;
}

/**
 * Generates deterministic Code 39 SVG bar positions for printable shipment labels.
 * Compatible with expo-camera's `code39` scanner in apps/delivery.
 */
export function encodeCode39Bars(
  rawText: string,
  narrowWidth = 2,
  wideWidth = 5,
): ApiResult<{ bars: Code39Bar[]; totalWidth: number }> {
  const clean = normalizeShipmentTrackingNumber(rawText);
  if (!clean) {
    return { data: null, error: 'Barcode text cannot be empty.' };
  }
  const encoded = `*${clean}*`;
  const bars: Code39Bar[] = [];
  let cursor = 0;

  for (let i = 0; i < encoded.length; i += 1) {
    const ch = encoded[i] ?? '';
    const pattern = CODE39_PATTERNS[ch];
    if (!pattern) {
      return { data: null, error: `Unsupported Code 39 character: "${ch}".` };
    }
    for (let j = 0; j < pattern.length; j += 1) {
      const width = pattern[j] === 'w' ? wideWidth : narrowWidth;
      if (j % 2 === 0) {
        bars.push({ x: cursor, width });
      }
      cursor += width;
    }
    if (i < encoded.length - 1) {
      cursor += narrowWidth; // inter-character gap
    }
  }
  return { data: { bars, totalWidth: cursor }, error: null };
}

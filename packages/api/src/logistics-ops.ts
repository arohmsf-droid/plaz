import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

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
  }>
> {
  const trimmed = (input.note ?? '').trim();
  if (['reject', 'more_info', 'suspend'].includes(input.action) && trimmed.length < 5) {
    return {
      data: null,
      error: `Review note (min 5 characters) is mandatory for ${input.action}.`,
    };
  }
  const { data, error } = await supabase.rpc('review_delivery_partner', {
    p_partner_id: input.partnerId,
    p_action: input.action,
    p_note: trimmed || null,
    p_home_hub_id: input.homeHubId || null,
  });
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
    },
    error: null,
  };
}

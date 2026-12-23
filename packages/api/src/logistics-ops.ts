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

import { deliverySupabase } from './supabase';
import type {
  AssignmentRow,
  DeliveryAuthorisationRow,
  HubOption,
  NotificationRow,
  PartnerProfile,
  ShipmentRow,
  ShipmentStatus,
} from '../types';

export interface ApiResult<T> {
  data: T | null;
  error: string | null;
}

export interface PartnerDashboardPayload {
  profile: PartnerProfile | null;
  assignments: AssignmentRow[];
  shipments: ShipmentRow[];
  hubs: HubOption[];
  authorisations: DeliveryAuthorisationRow[];
  notifications: NotificationRow[];
}

export async function partnerSetAvailabilityRpc(
  isAvailable: boolean,
): Promise<ApiResult<{ ok: boolean; partner_id: string; status: string; is_available: boolean }>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const { data, error } = await deliverySupabase.rpc('partner_set_availability', {
    p_is_available: isAvailable,
  });
  if (error) {
    if (
      error.code === 'PGRST202' ||
      error.code === '42883' ||
      /could not find the function.*partner_set_availability|does not exist/i.test(error.message)
    ) {
      return {
        data: null,
        error:
          'Availability updates are temporarily unavailable until partner security migration 00043 is applied to this environment.',
      };
    }
    return { data: null, error: error.message };
  }
  return {
    data: data as { ok: boolean; partner_id: string; status: string; is_available: boolean },
    error: null,
  };
}

export async function fetchPartnerDashboardData(
  userId: string,
): Promise<ApiResult<PartnerDashboardPayload>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };

  const [pRes, aRes, sRes, hRes, nRes] = await Promise.all([
    deliverySupabase
      .from('delivery_partners')
      .select('id,partner_code,vehicle_type,has_cold_box,status,is_available,home_hub_id')
      .eq('user_id', userId)
      .maybeSingle(),
    deliverySupabase
      .from('delivery_assignments')
      .select('id,shipment_id,assignment_type,hub_id,status,partner_payout_inr,delivery_otp_verified,notes,created_at,completed_at')
      .order('created_at', { ascending: false })
      .limit(100),
    deliverySupabase
      .from('logistics_shipments')
      .select('id,tracking_number,order_id,seller_id,origin_hub_id,destination_hub_id,scope,status,actual_weight_kg,origin_received_at,destination_received_at,delivered_at,created_at')
      .order('created_at', { ascending: false })
      .limit(100),
    deliverySupabase
      .from('collection_hubs')
      .select('id,code,name,city,state')
      .eq('is_active', true)
      .order('code', { ascending: true }),
    deliverySupabase
      .from('notifications')
      .select('id,channel,title,body,read_at,created_at')
      .eq('user_id', userId)
      .order('created_at', { ascending: false })
      .limit(30),
  ]);

  const firstErr = pRes.error ?? aRes.error ?? sRes.error ?? hRes.error ?? nRes.error;
  if (firstErr) return { data: null, error: firstErr.message };

  const shipments = (sRes.data ?? []) as ShipmentRow[];
  const orderIds = Array.from(new Set(shipments.map((s) => s.order_id)));
  let authorisations: DeliveryAuthorisationRow[] = [];

  if (orderIds.length > 0) {
    const authRes = await deliverySupabase
      .from('customer_delivery_authorisations')
      .select('id,order_id,status,drop_location,drop_instructions,consent_version,consented_at')
      .in('order_id', orderIds);
    if (!authRes.error) {
      authorisations = (authRes.data ?? []) as DeliveryAuthorisationRow[];
    }
  }

  return {
    data: {
      profile: (pRes.data as PartnerProfile | null) ?? null,
      assignments: (aRes.data ?? []) as AssignmentRow[],
      shipments,
      hubs: (hRes.data ?? []) as HubOption[],
      authorisations,
      notifications: (nRes.data ?? []) as NotificationRow[],
    },
    error: null,
  };
}

/**
 * Transitions a partner's own assignment through safe non-terminal statuses.
 * Client code is NEVER permitted to set `completed` or mutate `delivery_otp_verified`.
 */
export async function transitionAssignmentStatusRpc(
  assignmentId: string,
  nextStatus: 'accepted' | 'picked_up' | 'in_transit' | 'failed',
  note?: string,
): Promise<ApiResult<{ id: string; status: string }>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const { data, error } = await deliverySupabase
    .from('delivery_assignments')
    .update({ status: nextStatus, notes: note?.trim() || null })
    .eq('id', assignmentId)
    .select('id,status')
    .single();
  if (error) return { data: null, error: error.message };
  return { data: data as { id: string; status: string }, error: null };
}

export async function transitionShipmentStatusRpc(input: {
  shipmentId: string;
  nextStatus: Exclude<ShipmentStatus, 'delivered'>;
  quantityExpected?: number;
  quantityObserved?: number;
  note?: string;
  hubId?: string;
}): Promise<ApiResult<{ ok: boolean; shipment_id: string; from_status: ShipmentStatus; to_status: ShipmentStatus }>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const trimmed = (input.note ?? '').trim();
  if ((input.nextStatus === 'exception' || input.nextStatus === 'returned') && trimmed.length < 5) {
    return { data: null, error: 'Reason (minimum 5 characters) is mandatory for exception or returned status.' };
  }
  const { data, error } = await deliverySupabase.rpc('advance_shipment_status', {
    p_shipment_id: input.shipmentId,
    p_next_status: input.nextStatus,
    p_quantity_expected: input.quantityExpected ?? null,
    p_quantity_observed: input.quantityObserved ?? null,
    p_note: trimmed || null,
    p_hub_id: input.hubId || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; shipment_id: string; from_status: ShipmentStatus; to_status: ShipmentStatus },
    error: null,
  };
}

export async function submitDeliveryPodRpc(input: {
  shipmentId: string;
  evidenceId: string;
  gpsLatitude: number;
  gpsLongitude: number;
  deliveryNote?: string;
}): Promise<
  ApiResult<{
    ok: boolean;
    pod_record_id: string;
    shipment_id: string;
    order_id: string;
    delivered_at: string;
    status: string;
  }>
> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const { data, error } = await deliverySupabase.rpc('submit_delivery_pod', {
    p_shipment_id: input.shipmentId,
    p_evidence_id: input.evidenceId.trim(),
    p_gps_latitude: input.gpsLatitude,
    p_gps_longitude: input.gpsLongitude,
    p_delivery_note: input.deliveryNote?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as {
      ok: boolean;
      pod_record_id: string;
      shipment_id: string;
      order_id: string;
      delivered_at: string;
      status: string;
    },
    error: null,
  };
}

export async function markNotificationRead(notificationId: string): Promise<ApiResult<null>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const { error } = await deliverySupabase
    .from('notifications')
    .update({ read_at: new Date().toISOString() })
    .eq('id', notificationId);
  if (error) return { data: null, error: error.message };
  return { data: null, error: null };
}

/**
 * Marks all unread notifications belonging to the authenticated partner as read.
 * Uses migration 00045 RPC when present; falls back safely to updating ONLY
 * `read_at` under RLS policy `notifications_mark_read` + 00014 column guard.
 */
export async function markAllNotificationsReadMobile(userId: string): Promise<ApiResult<number>> {
  if (!deliverySupabase) return { data: null, error: 'Supabase client is not configured.' };
  const { data: rpcData, error: rpcErr } = await deliverySupabase.rpc('mark_all_notifications_read');
  if (!rpcErr && rpcData && typeof rpcData === 'object') {
    return { data: Number((rpcData as { updated_count?: number }).updated_count ?? 0), error: null };
  }
  const missingRpc =
    rpcErr &&
    (rpcErr.code === 'PGRST202' ||
      rpcErr.code === '42883' ||
      /could not find the function.*mark_all_notifications_read|does not exist/i.test(rpcErr.message));
  if (!missingRpc && rpcErr) return { data: null, error: rpcErr.message };

  const { error: updErr, count } = await deliverySupabase
    .from('notifications')
    .update({ read_at: new Date().toISOString() }, { count: 'exact' })
    .eq('user_id', userId)
    .is('read_at', null);
  if (updErr) return { data: null, error: updErr.message };
  return { data: count ?? 0, error: null };
}

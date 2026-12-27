import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export type DeliveryIssueType =
  | 'parcel_not_received'
  | 'wrong_drop_location'
  | 'missing_items'
  | 'damaged_parcel'
  | 'other';

export interface CustomerDeliveryAuthorisation {
  id: string;
  order_id: string;
  customer_id: string;
  revision_id: string | null;
  status: 'authorised' | 'revoked';
  drop_location: string;
  drop_instructions: string | null;
  consent_version: string;
  consented_at: string;
}

export interface DeliveryPodRecord {
  id: string;
  shipment_id: string;
  order_id: string;
  assignment_id: string;
  delivery_partner_id: string;
  evidence_id: string;
  authorisation_id: string;
  gps_latitude: number;
  gps_longitude: number;
  delivery_note: string | null;
  drop_location_snapshot: string;
  delivered_at: string;
}

export interface DeliveryComplaintRow {
  id: string;
  ticket_number: string;
  order_id: string | null;
  customer_id: string | null;
  category: string;
  priority: string;
  subject: string;
  description: string;
  status: string;
  resolution_notes: string | null;
  resolved_at: string | null;
  created_at: string;
}

export async function customerSetDeliveryAuthorisation(
  supabase: SupabaseClient,
  input: {
    orderId: string;
    dropLocation: string;
    dropInstructions?: string;
    ackLeaveParcel: boolean;
    ackNoWait: boolean;
    ackNotifyAfter: boolean;
    ackAccessibleLocation: boolean;
    ackUnattendedRisks: boolean;
    revisionId?: string;
  },
): Promise<ApiResult<{ ok: boolean; authorisation_id: string; order_id: string; status: string; consent_version: string }>> {
  const loc = input.dropLocation.trim();
  if (loc.length < 5) {
    return { data: null, error: 'Drop location description (min 5 characters) is required.' };
  }
  if (
    !input.ackLeaveParcel ||
    !input.ackNoWait ||
    !input.ackNotifyAfter ||
    !input.ackAccessibleLocation ||
    !input.ackUnattendedRisks
  ) {
    return { data: null, error: 'All 5 Drop-and-Go acknowledgements must be accepted.' };
  }
  const { data, error } = await supabase.rpc('customer_set_delivery_authorisation', {
    p_order_id: input.orderId,
    p_drop_location: loc,
    p_drop_instructions: input.dropInstructions?.trim() || null,
    p_ack_leave_parcel: input.ackLeaveParcel,
    p_ack_no_wait: input.ackNoWait,
    p_ack_notify_after: input.ackNotifyAfter,
    p_ack_accessible_location: input.ackAccessibleLocation,
    p_ack_unattended_risks: input.ackUnattendedRisks,
    p_revision_id: input.revisionId || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; authorisation_id: string; order_id: string; status: string; consent_version: string },
    error: null,
  };
}

export async function submitDeliveryPod(
  supabase: SupabaseClient,
  input: {
    shipmentId: string;
    evidenceId: string;
    gpsLatitude: number;
    gpsLongitude: number;
    deliveryNote?: string;
  },
): Promise<ApiResult<{ ok: boolean; pod_record_id: string; shipment_id: string; order_id: string; delivered_at: string; status: string }>> {
  if (!input.evidenceId.trim()) {
    return { data: null, error: 'Delivery photograph evidence ID is required.' };
  }
  if (
    !Number.isFinite(input.gpsLatitude) ||
    input.gpsLatitude < -90 ||
    input.gpsLatitude > 90 ||
    !Number.isFinite(input.gpsLongitude) ||
    input.gpsLongitude < -180 ||
    input.gpsLongitude > 180
  ) {
    return { data: null, error: 'Valid GPS latitude (-90..90) and longitude (-180..180) are required.' };
  }
  const { data, error } = await supabase.rpc('submit_delivery_pod', {
    p_shipment_id: input.shipmentId,
    p_evidence_id: input.evidenceId.trim(),
    p_gps_latitude: input.gpsLatitude,
    p_gps_longitude: input.gpsLongitude,
    p_delivery_note: input.deliveryNote?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; pod_record_id: string; shipment_id: string; order_id: string; delivered_at: string; status: string },
    error: null,
  };
}

export async function customerReportDeliveryIssue(
  supabase: SupabaseClient,
  orderId: string,
  issueType: DeliveryIssueType,
  description: string,
): Promise<ApiResult<{ ok: boolean; complaint_id: string; ticket_number: string; status: string }>> {
  const desc = description.trim();
  if (desc.length < 5) {
    return { data: null, error: 'Issue description (min 5 characters) is required.' };
  }
  const { data, error } = await supabase.rpc('customer_report_delivery_issue', {
    p_order_id: orderId,
    p_issue_type: issueType,
    p_description: desc,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; complaint_id: string; ticket_number: string; status: string },
    error: null,
  };
}

export async function adminResolveDeliveryComplaint(
  supabase: SupabaseClient,
  complaintId: string,
  resolutionStatus: 'investigating' | 'resolved' | 'closed',
  resolutionNotes: string,
): Promise<ApiResult<{ ok: boolean; complaint_id: string; status: string }>> {
  const notes = resolutionNotes.trim();
  if (notes.length < 10) {
    return { data: null, error: 'Resolution notes (min 10 characters) are mandatory.' };
  }
  const { data, error } = await supabase.rpc('admin_resolve_delivery_complaint', {
    p_complaint_id: complaintId,
    p_resolution_status: resolutionStatus,
    p_resolution_notes: notes,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; complaint_id: string; status: string },
    error: null,
  };
}

export async function fetchDeliveryAuthorisations(
  supabase: SupabaseClient,
  orderIds: string[],
): Promise<ApiResult<CustomerDeliveryAuthorisation[]>> {
  if (orderIds.length === 0) return { data: [], error: null };
  const { data, error } = await supabase
    .from('customer_delivery_authorisations')
    .select('id, order_id, customer_id, revision_id, status, drop_location, drop_instructions, consent_version, consented_at')
    .in('order_id', orderIds);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as CustomerDeliveryAuthorisation[], error: null };
}

export async function fetchDeliveryPodRecords(
  supabase: SupabaseClient,
  orderIds?: string[],
): Promise<ApiResult<DeliveryPodRecord[]>> {
  let query = supabase
    .from('delivery_pod_records')
    .select('id, shipment_id, order_id, assignment_id, delivery_partner_id, evidence_id, authorisation_id, gps_latitude, gps_longitude, delivery_note, drop_location_snapshot, delivered_at')
    .order('delivered_at', { ascending: false })
    .limit(100);
  if (orderIds && orderIds.length > 0) {
    query = query.in('order_id', orderIds);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as DeliveryPodRecord[], error: null };
}

export async function fetchDeliveryComplaints(
  supabase: SupabaseClient,
  category?: 'all' | 'delivery' | 'quality' | 'payment' | 'refund' | 'compliance',
): Promise<ApiResult<DeliveryComplaintRow[]>> {
  let query = supabase
    .from('complaints')
    .select('id, ticket_number, order_id, customer_id, category, priority, subject, description, status, resolution_notes, resolved_at, created_at')
    .order('created_at', { ascending: false })
    .limit(100);
  if (category && category !== 'all') {
    query = query.eq('category', category);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as DeliveryComplaintRow[], error: null };
}

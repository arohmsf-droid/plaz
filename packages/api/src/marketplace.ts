import type { SupabaseClient } from '@supabase/supabase-js';
import type { PlazRole } from '@plaz/types';

export interface ApiResult<T> {
  data: T | null;
  error: string | null;
}

export interface PublicSellerProfile {
  id: string;
  business_name: string;
  slug: string;
  description: string | null;
  status: string;
  city: string | null;
  state: string | null;
  is_custom_pack_friendly: boolean;
  operating_hours_json: Record<string, unknown> | null;
}

export interface PublicCollectionHub {
  id: string;
  code: string;
  name: string;
  hub_type: string;
  city: string;
  state: string;
  has_cold_storage: boolean;
  operating_hours_json: Record<string, unknown> | null;
  is_active: boolean;
}

export interface PublicProductBadge {
  id: string;
  badge_id: string;
  badge_code: string;
  badge_name: string;
  badge_category: string;
  seller_id: string;
  product_id: string | null;
  awarded_at: string;
  expires_at: string | null;
}

export interface PublicDisclosureItem {
  id: string;
  display_title: string;
  document_type: string;
  source_scope: string;
  issuing_authority: string | null;
  safe_reference_number: string | null;
  scope_disclaimer: string;
  issue_date: string | null;
  testing_date: string | null;
  expiry_date: string | null;
  display_status: string;
  version: number;
}

export interface CustomerOrderSummary {
  id: string;
  order_number: string;
  order_type: string;
  status: string;
  grand_total_inr: number;
  currency: string;
  placed_at: string | null;
  created_at: string;
}

export interface CustomerShipmentSummary {
  id: string;
  tracking_number: string;
  order_id: string;
  scope: string;
  status: string;
  customer_delivery_charge_inr: number;
  origin_received_at: string | null;
  destination_received_at: string | null;
  delivered_at: string | null;
  updated_at: string;
}

export interface CustomerPaymentSummary {
  id: string;
  order_id: string;
  gateway_name: string;
  payment_method: string | null;
  amount_inr: number;
  currency: string;
  status: string;
  captured_at: string | null;
  expires_at?: string | null;
  created_at: string;
}

export interface SellerOrderSummaryRow {
  order_item_id: string;
  order_id: string;
  order_number: string;
  order_type: string;
  order_status: string;
  requested_delivery_date: string | null;
  placed_at: string | null;
  seller_id: string;
  product_id: string;
  product_name_snapshot: string;
  quantity: number;
  unit_price_inr: number;
  line_subtotal_inr: number;
  commission_inr: number;
  seller_platform_fee_inr: number;
  seller_delivery_share_inr: number;
  fulfilment_status: string;
  delivery_city: string | null;
  delivery_state: string | null;
  delivery_postal_code: string | null;
}

export interface SellerSettlementRow {
  id: string;
  settlement_number: string;
  period_start: string;
  period_end: string;
  gross_order_value_inr: number;
  commissions_inr: number;
  seller_platform_fees_inr: number;
  seller_delivery_shares_inr: number;
  refunds_deducted_inr: number;
  net_payout_inr: number;
  status: string;
  hold_reason: string | null;
}

export interface NotificationRow {
  id: string;
  channel: string;
  title: string;
  body: string;
  data_json: Record<string, unknown> | null;
  read_at: string | null;
  created_at: string;
}

export interface PartnerAssignmentRow {
  id: string;
  shipment_id: string;
  assignment_type: string;
  status: string;
  partner_payout_inr: number;
  delivery_otp_verified: boolean;
  pod_verified?: boolean;
  completed_at: string | null;
  created_at: string;
}

export interface BackgroundJobSummary {
  id: string;
  job_type: string;
  status: string;
  attempts: number;
  max_attempts: number;
  last_error: string | null;
  dedup_key: string | null;
  scheduled_for: string;
  updated_at: string;
}

// =============================================================================
// Auth & Role Helpers
// =============================================================================

export async function getCurrentUserRoles(supabase: SupabaseClient): Promise<ApiResult<PlazRole[]>> {
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) {
    return { data: [], error: userErr?.message ?? null };
  }
  const { data, error } = await supabase
    .from('user_roles')
    .select('role')
    .eq('user_id', userData.user.id);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []).map((r) => r.role as PlazRole), error: null };
}

export function hasAnyRole(userRoles: readonly PlazRole[], allowed: readonly PlazRole[]): boolean {
  return userRoles.some((r) => allowed.includes(r));
}

// =============================================================================
// Public Safe Views & RPCs (00017 / 00018 / 00021)
// =============================================================================

export async function fetchPublicSellerBySlug(
  supabase: SupabaseClient,
  slug: string,
): Promise<ApiResult<PublicSellerProfile>> {
  const { data, error } = await supabase
    .from('public_seller_profiles')
    .select('id,business_name,slug,description,status,city,state,is_custom_pack_friendly,operating_hours_json')
    .eq('slug', slug)
    .maybeSingle();
  if (error) return { data: null, error: error.message };
  return { data: (data as PublicSellerProfile | null) ?? null, error: null };
}

export async function fetchPublicCategories(
  supabase: SupabaseClient,
): Promise<ApiResult<Array<{ id: string; name: string; slug: string; requires_cold_chain: boolean; requires_fssai: boolean }>>> {
  const { data, error } = await supabase
    .from('product_categories')
    .select('id,name,slug,requires_cold_chain,requires_fssai')
    .eq('is_active', true)
    .order('sort_order', { ascending: true });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as Array<{ id: string; name: string; slug: string; requires_cold_chain: boolean; requires_fssai: boolean }>, error: null };
}

export async function fetchPublicProductBadges(
  supabase: SupabaseClient,
  productId?: string,
): Promise<ApiResult<PublicProductBadge[]>> {
  let q = supabase
    .from('public_product_badges')
    .select('id,badge_id,badge_code,badge_name,badge_category,seller_id,product_id,awarded_at,expires_at');
  if (productId) q = q.eq('product_id', productId);
  const { data, error } = await q;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PublicProductBadge[], error: null };
}

export async function fetchPublicCollectionHubs(
  supabase: SupabaseClient,
): Promise<ApiResult<PublicCollectionHub[]>> {
  const { data, error } = await supabase
    .from('public_collection_hubs')
    .select('id,code,name,hub_type,city,state,has_cold_storage,operating_hours_json,is_active')
    .order('name', { ascending: true });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PublicCollectionHub[], error: null };
}

export async function getPublicDisclosures(
  supabase: SupabaseClient,
  params: { productId?: string | null; sellerId?: string | null },
): Promise<ApiResult<PublicDisclosureItem[]>> {
  const { data, error } = await supabase.rpc('get_public_customer_disclosures', {
    p_product_id: params.productId ?? null,
    p_seller_id: params.sellerId ?? null,
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PublicDisclosureItem[], error: null };
}

export async function getDeliveryQuote(
  supabase: SupabaseClient,
  params: {
    scope: 'same_city' | 'inter_city' | 'hyperlocal';
    categoryId?: string | null;
    actualWeightKg: number;
    lengthCm?: number;
    widthCm?: number;
    heightCm?: number;
    distanceKm?: number;
    requiresColdChain?: boolean;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.rpc('calculate_delivery_quote', {
    p_scope: params.scope,
    p_category_id: params.categoryId ?? null,
    p_actual_weight_kg: params.actualWeightKg,
    p_length_cm: params.lengthCm ?? 10,
    p_width_cm: params.widthCm ?? 10,
    p_height_cm: params.heightCm ?? 10,
    p_distance_km: params.distanceKm ?? 5,
    p_requires_cold_chain: Boolean(params.requiresColdChain),
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function getOfferAvailability(
  supabase: SupabaseClient,
  offerId: string,
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.rpc('get_offer_availability', { p_offer_id: offerId });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

// =============================================================================
// Customer Private Reads & Checkout Edge Functions
// =============================================================================

export interface CustomerRefundSummary {
  id: string;
  order_id: string;
  payment_id: string;
  amount_inr: number;
  reason: string;
  status: string;
  completed_at: string | null;
  created_at: string;
}

export async function fetchCustomerOrdersBundle(supabase: SupabaseClient): Promise<
  ApiResult<{
    orders: CustomerOrderSummary[];
    shipments: CustomerShipmentSummary[];
    payments: CustomerPaymentSummary[];
    refunds: CustomerRefundSummary[];
  }>
> {
  const [ordRes, shipRes, payRes, refRes] = await Promise.all([
    supabase
      .from('orders')
      .select('id,order_number,order_type,status,grand_total_inr,currency,placed_at,created_at')
      .order('created_at', { ascending: false })
      .limit(50),
    supabase
      .from('customer_shipment_summary')
      .select('id,tracking_number,order_id,scope,status,customer_delivery_charge_inr,origin_received_at,destination_received_at,delivered_at,updated_at')
      .order('updated_at', { ascending: false })
      .limit(50),
    supabase
      .from('customer_payments_view')
      .select('id,order_id,gateway_name,payment_method,amount_inr,currency,status,captured_at,expires_at,created_at')
      .order('created_at', { ascending: false })
      .limit(50),
    supabase
      .from('refunds')
      .select('id,order_id,payment_id,amount_inr,reason,status,completed_at,created_at')
      .order('created_at', { ascending: false })
      .limit(50),
  ]);

  if (ordRes.error) return { data: null, error: ordRes.error.message };
  if (shipRes.error) return { data: null, error: shipRes.error.message };
  if (payRes.error) return { data: null, error: payRes.error.message };
  if (refRes.error) return { data: null, error: refRes.error.message };

  return {
    data: {
      orders: (ordRes.data ?? []) as CustomerOrderSummary[],
      shipments: (shipRes.data ?? []) as CustomerShipmentSummary[],
      payments: (payRes.data ?? []) as CustomerPaymentSummary[],
      refunds: (refRes.data ?? []) as CustomerRefundSummary[],
    },
    error: null,
  };
}

export async function reserveOfferCapacity(
  supabase: SupabaseClient,
  params: {
    offerId: string;
    variantId: string;
    unitsRequested: number;
    idempotencyKey: string;
    ttlMinutes?: number;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('offer-reserve-capacity', { body: params });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function createPaymentOrder(
  supabase: SupabaseClient,
  params: { orderId: string; paymentMethod: 'upi' | 'card' | 'netbanking' },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('payments-create-order', { body: params });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

// =============================================================================
// Seller Private Views & Notification Read Guard (00014 / 00018)
// =============================================================================

export async function fetchSellerOrderSummary(
  supabase: SupabaseClient,
): Promise<ApiResult<SellerOrderSummaryRow[]>> {
  const { data, error } = await supabase
    .from('seller_order_summary')
    .select('*')
    .order('placed_at', { ascending: false })
    .limit(50);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as SellerOrderSummaryRow[], error: null };
}

export async function fetchSellerSettlements(
  supabase: SupabaseClient,
): Promise<ApiResult<SellerSettlementRow[]>> {
  const { data, error } = await supabase
    .from('seller_settlements')
    .select('id,settlement_number,period_start,period_end,gross_order_value_inr,commissions_inr,seller_platform_fees_inr,seller_delivery_shares_inr,refunds_deducted_inr,net_payout_inr,status,hold_reason')
    .order('period_end', { ascending: false })
    .limit(50);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as SellerSettlementRow[], error: null };
}

export async function fetchUserNotifications(
  supabase: SupabaseClient,
): Promise<ApiResult<NotificationRow[]>> {
  const { data, error } = await supabase
    .from('notifications')
    .select('id,channel,title,body,data_json,read_at,created_at')
    .order('created_at', { ascending: false })
    .limit(30);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as NotificationRow[], error: null };
}

/** Updates ONLY read_at — complies with migration 00014 notification column guard. */
export async function markNotificationRead(
  supabase: SupabaseClient,
  notificationId: string,
): Promise<ApiResult<{ readAt: string }>> {
  const readAt = new Date().toISOString();
  const { error } = await supabase
    .from('notifications')
    .update({ read_at: readAt })
    .eq('id', notificationId);
  if (error) return { data: null, error: error.message };
  return { data: { readAt }, error: null };
}

// =============================================================================
// Admin Operations (A1 Edge Functions & Frozen 00025 RPCs)
// =============================================================================

export async function adminGenerateSettlement(
  supabase: SupabaseClient,
  params: {
    sellerId: string;
    periodStart: string;
    periodEnd: string;
    adjustmentsInr?: number;
    extraRefundsInr?: number;
    notes?: string;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('settlements-generate', { body: params });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminProcessRefund(
  supabase: SupabaseClient,
  params: { refundId: string; gatewayRefundId?: string; complete?: boolean },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('refunds-process', { body: params });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export type HeldSettlementDecision =
  | 'hold_pending_recovery'
  | 'seller_remitted_offline'
  | 'waived_writeoff'
  | 'manual_adjustment_resolved'
  | 'disputed';

export async function adminResolveHeldSettlement(
  supabase: SupabaseClient,
  params: {
    settlementId: string;
    decision: HeldSettlementDecision;
    reason: string;
    resolutionNotes: string;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const trimmedReason = params.reason.trim();
  const trimmedNotes = params.resolutionNotes.trim();
  if (trimmedReason.length < 5) {
    return { data: null, error: 'Review reason must be at least 5 characters.' };
  }
  if (trimmedNotes.length < 10) {
    return { data: null, error: 'Resolution notes must be at least 10 characters.' };
  }
  const { data, error } = await supabase.rpc('resolve_held_settlement', {
    p_settlement_id: params.settlementId,
    p_decision: params.decision,
    p_reason: trimmedReason,
    p_resolution_notes: trimmedNotes,
    p_actor_user_id: null, // DB enforces COALESCE(auth.uid(), p_actor_user_id)
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminLegalRestrictEvidence(
  supabase: SupabaseClient,
  params: {
    table:
      | 'seller_documents'
      | 'lab_reports'
      | 'quality_inspections'
      | 'seller_media'
      | 'customer_disclosures'
      | 'product_images'
      | 'order_evidence';
    id: string;
    reason: string;
    orderRef?: string;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.rpc('legal_restrict_evidence', {
    p_table: params.table,
    p_id: params.id,
    p_reason: params.reason,
    p_order_ref: params.orderRef ?? null,
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminLegalRestoreEvidence(
  supabase: SupabaseClient,
  params: {
    table:
      | 'seller_documents'
      | 'lab_reports'
      | 'quality_inspections'
      | 'seller_media'
      | 'product_images'
      | 'order_evidence';
    id: string;
    reason: string;
  },
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.rpc('legal_restore_evidence', {
    p_table: params.table,
    p_id: params.id,
    p_reason: params.reason,
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminTriggerExpiryAlerts(
  supabase: SupabaseClient,
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('verification-expiry-alerts', { body: {} });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminTriggerLegalEraseWorker(
  supabase: SupabaseClient,
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('media-legal-erase-worker', { body: {} });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function adminFetchBackgroundJobs(
  supabase: SupabaseClient,
): Promise<ApiResult<BackgroundJobSummary[]>> {
  const { data, error } = await supabase
    .from('background_jobs')
    .select('id,job_type,status,attempts,max_attempts,last_error,dedup_key,scheduled_for,updated_at')
    .order('updated_at', { ascending: false })
    .limit(50);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as BackgroundJobSummary[], error: null };
}

// =============================================================================
// Partner / Delivery Assignments & Shipments
// =============================================================================

export async function fetchPartnerAssignments(
  supabase: SupabaseClient,
  assignmentType?: string,
): Promise<ApiResult<PartnerAssignmentRow[]>> {
  let q = supabase
    .from('delivery_assignments')
    .select('id,shipment_id,assignment_type,status,partner_payout_inr,delivery_otp_verified,pod_verified,completed_at,created_at')
    .order('created_at', { ascending: false })
    .limit(50);
  if (assignmentType) q = q.eq('assignment_type', assignmentType);
  const { data, error } = await q;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PartnerAssignmentRow[], error: null };
}

export async function fetchPartnerShipments(
  supabase: SupabaseClient,
): Promise<ApiResult<CustomerShipmentSummary[]>> {
  const { data, error } = await supabase
    .from('customer_shipment_summary')
    .select('id,tracking_number,order_id,scope,status,customer_delivery_charge_inr,origin_received_at,destination_received_at,delivered_at,updated_at')
    .order('updated_at', { ascending: false })
    .limit(50);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as CustomerShipmentSummary[], error: null };
}

// =============================================================================
// Customer Support & Complaints Persistence (RLS-enforced on public.complaints)
// =============================================================================

export type CustomerComplaintCategory =
  | 'quality'
  | 'delivery'
  | 'payment'
  | 'refund'
  | 'compliance';

export interface CustomerComplaintRow {
  id: string;
  ticket_number: string;
  order_id: string | null;
  customer_id: string | null;
  category: CustomerComplaintCategory;
  priority: string;
  subject: string;
  description: string;
  status: string;
  resolution_notes: string | null;
  created_at: string;
}

export async function createCustomerComplaint(
  supabase: SupabaseClient,
  input: {
    category: CustomerComplaintCategory;
    subject: string;
    description: string;
    orderId?: string | null;
    priority?: 'low' | 'normal' | 'high' | 'urgent';
  },
): Promise<ApiResult<CustomerComplaintRow>> {
  const subject = input.subject.trim();
  const description = input.description.trim();
  if (subject.length < 3) {
    return { data: null, error: 'Subject must be at least 3 characters.' };
  }
  if (description.length < 10) {
    return { data: null, error: 'Description must be at least 10 characters.' };
  }

  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) {
    return { data: null, error: 'Please sign in to submit a support ticket.' };
  }

  const { data: customer, error: custErr } = await supabase
    .from('customers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (custErr) return { data: null, error: custErr.message };
  if (!customer?.id) {
    return { data: null, error: 'Customer profile not found for this account.' };
  }

  const ticketNumber = `TKT-${Date.now().toString(36).toUpperCase()}-${Math.random()
    .toString(36)
    .slice(2, 6)
    .toUpperCase()}`;

  const { data, error } = await supabase
    .from('complaints')
    .insert({
      ticket_number: ticketNumber,
      customer_id: customer.id as string,
      order_id: input.orderId?.trim() || null,
      category: input.category,
      priority: input.priority ?? 'normal',
      subject,
      description,
    })
    .select(
      'id,ticket_number,order_id,customer_id,category,priority,subject,description,status,resolution_notes,created_at',
    )
    .single();

  if (error) return { data: null, error: error.message };
  return { data: data as CustomerComplaintRow, error: null };
}

export async function fetchCustomerComplaints(
  supabase: SupabaseClient,
): Promise<ApiResult<CustomerComplaintRow[]>> {
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) return { data: [], error: null };

  const { data, error } = await supabase
    .from('complaints')
    .select(
      'id,ticket_number,order_id,customer_id,category,priority,subject,description,status,resolution_notes,created_at',
    )
    .order('created_at', { ascending: false })
    .limit(30);

  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as CustomerComplaintRow[], error: null };
}

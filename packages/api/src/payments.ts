import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export interface CustomerPaymentEligibility {
  allowed: boolean;
  reason?: string;
  payable_amount_inr?: number;
  revision_id?: string | null;
}

export interface CustomerPaymentAttemptResponse {
  payment: {
    id: string;
    order_id: string;
    revision_id: string | null;
    amount_inr: number;
    currency: string;
    status: string;
    gateway_name: string;
    gateway_order_id: string | null;
    idempotent: boolean;
  };
  gatewayConfigured: boolean;
  publicKeyId: string | null;
}

export async function checkOrderPaymentEligibility(
  supabase: SupabaseClient,
  orderId: string,
): Promise<ApiResult<CustomerPaymentEligibility>> {
  const { data, error } = await supabase.rpc('is_order_payment_allowed', {
    p_order_id: orderId,
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? { allowed: false, reason: 'unknown' }) as CustomerPaymentEligibility, error: null };
}

export async function initiateCustomerOrderPayment(
  supabase: SupabaseClient,
  orderId: string,
  idempotencyKey: string,
  paymentMethod: 'upi' | 'card' | 'netbanking' = 'upi',
): Promise<ApiResult<CustomerPaymentAttemptResponse>> {
  const { data, error } = await supabase.functions.invoke('payments-create-order', {
    body: { orderId, idempotencyKey, paymentMethod },
  });
  if (error) return { data: null, error: error.message };
  if ((data as { error?: string })?.error) {
    return { data: null, error: String((data as { error?: string }).error) };
  }
  return { data: data as CustomerPaymentAttemptResponse, error: null };
}

export async function fetchCustomerPaymentStatus(
  supabase: SupabaseClient,
  orderId: string,
): Promise<ApiResult<{ orderId: string; orderStatus: string; payment: Record<string, unknown> | null }>> {
  const { data, error } = await supabase.functions.invoke('payments-status', {
    body: { orderId },
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { orderId: string; orderStatus: string; payment: Record<string, unknown> | null },
    error: null,
  };
}

export async function verifyCustomerPaymentCallback(
  supabase: SupabaseClient,
  input: {
    orderId: string;
    gatewayOrderId: string;
    gatewayPaymentId: string;
    signature: string;
  },
): Promise<ApiResult<{ verified: boolean; status: string; paymentId?: string }>> {
  const { data, error } = await supabase.functions.invoke('payments-verify-callback', {
    body: input,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { verified: boolean; status: string; paymentId?: string },
    error: null,
  };
}

export interface AdminPaymentAttemptRow {
  id: string;
  order_id: string;
  revision_id: string | null;
  gateway_name: string;
  gateway_order_id: string | null;
  payment_method: string | null;
  amount_inr: number;
  currency: string;
  status: string;
  expires_at: string | null;
  captured_at: string | null;
  failed_at: string | null;
  created_at: string;
}

export interface ReconciliationExceptionRow {
  id: string;
  exception_type: string;
  severity: string;
  order_id: string | null;
  payment_id: string | null;
  gateway_payment_id: string | null;
  expected_amount_inr: number | null;
  observed_amount_inr: number | null;
  description: string;
  status: string;
  resolution_notes: string | null;
  resolved_at: string | null;
  created_at: string;
}

export async function expireStalePaymentAttempts(
  supabase: SupabaseClient,
  orderId?: string,
): Promise<ApiResult<{ ok: boolean; expired_count: number; expired_payment_ids: string[]; executed_at: string }>> {
  const { data, error } = await supabase.rpc('expire_stale_payment_attempts', {
    p_order_id: orderId || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; expired_count: number; expired_payment_ids: string[]; executed_at: string },
    error: null,
  };
}

export async function adminSearchPayments(
  supabase: SupabaseClient,
  filters?: { status?: string; orderId?: string; fromDate?: string; toDate?: string },
): Promise<ApiResult<AdminPaymentAttemptRow[]>> {
  let query = supabase
    .from('payments')
    .select('id, order_id, revision_id, gateway_name, gateway_order_id, payment_method, amount_inr, currency, status, expires_at, captured_at, failed_at, created_at')
    .order('created_at', { ascending: false })
    .limit(100);
  if (filters?.status && filters.status !== 'all') {
    query = query.eq('status', filters.status);
  }
  if (filters?.orderId?.trim()) {
    query = query.eq('order_id', filters.orderId.trim());
  }
  if (filters?.fromDate?.trim()) {
    query = query.gte('created_at', `${filters.fromDate.trim()}T00:00:00.000Z`);
  }
  if (filters?.toDate?.trim()) {
    query = query.lte('created_at', `${filters.toDate.trim()}T23:59:59.999Z`);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as AdminPaymentAttemptRow[], error: null };
}

export async function adminFetchOrderPaymentHistory(
  supabase: SupabaseClient,
  orderId: string,
): Promise<ApiResult<AdminPaymentAttemptRow[]>> {
  const { data, error } = await supabase
    .from('payments')
    .select('id, order_id, revision_id, gateway_name, gateway_order_id, payment_method, amount_inr, currency, status, expires_at, captured_at, failed_at, created_at')
    .eq('order_id', orderId.trim())
    .order('created_at', { ascending: false });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as AdminPaymentAttemptRow[], error: null };
}

export async function adminFetchReconciliationExceptions(
  supabase: SupabaseClient,
  status?: string,
): Promise<ApiResult<ReconciliationExceptionRow[]>> {
  let query = supabase
    .from('reconciliation_exceptions')
    .select('id, exception_type, severity, order_id, payment_id, gateway_payment_id, expected_amount_inr, observed_amount_inr, description, status, resolution_notes, resolved_at, created_at')
    .order('created_at', { ascending: false })
    .limit(100);
  if (status && status !== 'all') {
    query = query.eq('status', status);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as ReconciliationExceptionRow[], error: null };
}

export async function adminResolveReconciliationException(
  supabase: SupabaseClient,
  exceptionId: string,
  status: 'investigating' | 'resolved' | 'waived',
  resolutionNotes: string,
): Promise<ApiResult<{ ok: boolean; exception_id: string; from_status: string; to_status: string }>> {
  const trimmed = resolutionNotes.trim();
  if (trimmed.length < 10) {
    return { data: null, error: 'Resolution notes (min 10 characters) are mandatory.' };
  }
  const { data, error } = await supabase.rpc('admin_resolve_reconciliation_exception', {
    p_exception_id: exceptionId,
    p_status: status,
    p_resolution_notes: trimmed,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; exception_id: string; from_status: string; to_status: string },
    error: null,
  };
}

export interface WebhookEventQueueRow {
  id: string;
  gateway_name: string;
  gateway_event_id: string;
  event_type: string;
  signature_valid: boolean;
  processing_status: string;
  attempt_count: number;
  max_attempts: number;
  next_retry_at: string | null;
  error_message: string | null;
  received_at: string;
  processed_at: string | null;
}

export interface GatewaySettlementBatchRow {
  id: string;
  gateway_name: string;
  batch_reference: string;
  period_start: string;
  period_end: string;
  gross_captured_inr: number;
  net_settled_inr: number;
  status: string;
  metadata_json: Record<string, unknown>;
  updated_at: string;
}

export async function adminFetchWebhookQueue(
  supabase: SupabaseClient,
  status?: string,
): Promise<ApiResult<WebhookEventQueueRow[]>> {
  let query = supabase
    .from('payment_webhook_events')
    .select('id, gateway_name, gateway_event_id, event_type, signature_valid, processing_status, attempt_count, max_attempts, next_retry_at, error_message, received_at, processed_at')
    .order('received_at', { ascending: false })
    .limit(100);
  if (status && status !== 'all') {
    query = query.eq('processing_status', status);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as WebhookEventQueueRow[], error: null };
}

export async function adminRequeueWebhookEvent(
  supabase: SupabaseClient,
  eventId: string,
  reason: string,
): Promise<ApiResult<{ ok: boolean; event_id: string; status: string }>> {
  const trimmed = reason.trim();
  if (trimmed.length < 10) {
    return { data: null, error: 'Reason (min 10 characters) is mandatory to requeue an event.' };
  }
  const { data, error } = await supabase.rpc('admin_requeue_webhook_event', {
    p_event_id: eventId,
    p_reason: trimmed,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as { ok: boolean; event_id: string; status: string }, error: null };
}

export async function adminFetchSettlementBatches(
  supabase: SupabaseClient,
): Promise<ApiResult<GatewaySettlementBatchRow[]>> {
  const { data, error } = await supabase
    .from('gateway_settlement_batches')
    .select('id, gateway_name, batch_reference, period_start, period_end, gross_captured_inr, net_settled_inr, status, metadata_json, updated_at')
    .order('updated_at', { ascending: false })
    .limit(50);
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as GatewaySettlementBatchRow[], error: null };
}

export async function adminTriggerRecoveryWorker(
  supabase: SupabaseClient,
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.functions.invoke('payments-recovery-worker', {
    body: {},
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? {}) as Record<string, unknown>, error: null };
}

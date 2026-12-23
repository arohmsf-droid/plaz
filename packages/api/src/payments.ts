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

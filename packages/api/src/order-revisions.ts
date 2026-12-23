import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export interface OrderRevisionRow {
  id: string;
  order_id: string;
  revision_number: number;
  status: 'awaiting_customer' | 'accepted' | 'cancelled' | 'superseded' | 'auto_cancelled_all_rejected';
  revised_subtotal_inr: number;
  revised_tax_inr: number;
  revised_platform_fee_inr: number;
  revised_delivery_charge_inr: number;
  revised_grand_total_inr: number;
  accepted_units: number;
  rejected_units: number;
  customer_decided_at: string | null;
  customer_note: string | null;
  created_at: string;
}

export async function fetchOrderRevisions(
  supabase: SupabaseClient,
  orderIds?: string[],
): Promise<ApiResult<OrderRevisionRow[]>> {
  let query = supabase
    .from('order_revisions')
    .select(
      'id,order_id,revision_number,status,revised_subtotal_inr,revised_tax_inr,revised_platform_fee_inr,revised_delivery_charge_inr,revised_grand_total_inr,accepted_units,rejected_units,customer_decided_at,customer_note,created_at',
    )
    .order('revision_number', { ascending: false })
    .limit(50);
  if (orderIds && orderIds.length > 0) {
    query = query.in('order_id', orderIds);
  }
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as OrderRevisionRow[], error: null };
}

export async function buildOrderRevisionIfReady(
  supabase: SupabaseClient,
  orderId: string,
): Promise<ApiResult<Record<string, unknown>>> {
  const { data, error } = await supabase.rpc('build_order_revision_if_ready', {
    p_order_id: orderId,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as Record<string, unknown>, error: null };
}

export async function respondToOrderRevision(
  supabase: SupabaseClient,
  revisionId: string,
  decision: 'accept' | 'cancel',
  note?: string,
): Promise<ApiResult<{ ok: boolean; revision_id: string; status: string; payable_amount_inr?: number; inventory_released_units?: number }>> {
  const { data, error } = await supabase.rpc('customer_respond_order_revision', {
    p_revision_id: revisionId,
    p_decision: decision,
    p_note: note?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; revision_id: string; status: string; payable_amount_inr?: number; inventory_released_units?: number },
    error: null,
  };
}

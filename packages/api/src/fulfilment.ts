import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export type FulfilmentDecision = 'accepted' | 'rejected' | 'partially_accepted';
export type AdminExceptionDecision = 'recovery_in_progress' | 'cancelled_refunded';

export interface FulfilmentItemDecision {
  order_item_id: string;
  accepted_quantity: number;
}

export interface FulfilmentGroupItemRow {
  id: string;
  order_id: string;
  product_id: string;
  product_name_snapshot: string;
  quantity: number;
  accepted_quantity: number | null;
  rejected_quantity: number | null;
  rejection_reason: string | null;
  fulfilment_status: string;
}

export interface FulfilmentGroupRow {
  id: string;
  order_id: string;
  seller_id: string;
  acceptance_status: string;
  rejected_reason: string | null;
  accepted_at: string | null;
  created_at: string;
  items: FulfilmentGroupItemRow[];
}

export interface RespondFulfilmentResult {
  ok: boolean;
  fulfilment_group_id: string;
  order_id: string;
  acceptance_status: FulfilmentDecision;
  accepted_units: number;
  rejected_units: number;
  inventory_released_units: number;
}

export async function fetchSellerFulfilmentGroups(
  supabase: SupabaseClient,
): Promise<ApiResult<FulfilmentGroupRow[]>> {
  const { data: userData, error: uErr } = await supabase.auth.getUser();
  if (uErr || !userData.user) return { data: null, error: uErr?.message ?? 'Sign in required.' };

  const { data: seller, error: sErr } = await supabase
    .from('sellers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (sErr) return { data: null, error: sErr.message };
  if (!seller?.id) return { data: null, error: 'Seller profile not found.' };

  const { data: groups, error: gErr } = await supabase
    .from('order_fulfilment_groups')
    .select('id,order_id,seller_id,acceptance_status,rejected_reason,accepted_at,created_at')
    .eq('seller_id', seller.id)
    .order('created_at', { ascending: false })
    .limit(50);
  if (gErr) return { data: null, error: gErr.message };
  const list = (groups ?? []) as Omit<FulfilmentGroupRow, 'items'>[];
  if (list.length === 0) return { data: [], error: null };

  const orderIds = Array.from(new Set(list.map((g) => g.order_id)));
  const { data: items, error: iErr } = await supabase
    .from('order_items')
    .select('id,order_id,product_id,product_name_snapshot,quantity,accepted_quantity,rejected_quantity,rejection_reason,fulfilment_status')
    .eq('seller_id', seller.id)
    .in('order_id', orderIds);
  if (iErr) return { data: null, error: iErr.message };

  const byOrder = new Map<string, FulfilmentGroupItemRow[]>();
  for (const row of (items ?? []) as FulfilmentGroupItemRow[]) {
    const arr = byOrder.get(row.order_id) ?? [];
    arr.push(row);
    byOrder.set(row.order_id, arr);
  }

  return {
    data: list.map((g) => ({ ...g, items: byOrder.get(g.order_id) ?? [] })),
    error: null,
  };
}

export async function respondToFulfilmentGroup(
  supabase: SupabaseClient,
  groupId: string,
  decision: FulfilmentDecision,
  reason?: string,
  itemDecisions?: FulfilmentItemDecision[],
): Promise<ApiResult<RespondFulfilmentResult>> {
  const trimmed = (reason ?? '').trim();
  if ((decision === 'rejected' || decision === 'partially_accepted') && trimmed.length < 5) {
    return { data: null, error: 'Reason (min 5 characters) is mandatory for reject or partial acceptance.' };
  }
  const { data, error } = await supabase.rpc('seller_respond_fulfilment_group', {
    p_group_id: groupId,
    p_decision: decision,
    p_reason: trimmed || null,
    p_item_decisions: decision === 'partially_accepted' ? itemDecisions ?? [] : null,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as RespondFulfilmentResult, error: null };
}

export async function adminResolveFulfilmentException(
  supabase: SupabaseClient,
  groupId: string,
  decision: AdminExceptionDecision,
  reason: string,
): Promise<ApiResult<{ ok: boolean; fulfilment_group_id: string; acceptance_status: string }>> {
  const trimmed = reason.trim();
  if (trimmed.length < 5) {
    return { data: null, error: 'Resolution reason (min 5 characters) is mandatory.' };
  }
  const { data, error } = await supabase.rpc('admin_resolve_fulfilment_exception', {
    p_group_id: groupId,
    p_decision: decision,
    p_reason: trimmed,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; fulfilment_group_id: string; acceptance_status: string },
    error: null,
  };
}

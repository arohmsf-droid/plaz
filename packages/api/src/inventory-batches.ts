import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export type InventoryAdjustMode = 'add' | 'reduce' | 'set';

export interface InventoryAdjustResult {
  ok: boolean;
  inventory_id: string;
  product_id: string;
  mode: InventoryAdjustMode;
  quantity_delta: number;
  available_quantity: number;
  reserved_quantity: number;
  net_available: number;
  low_stock_threshold: number;
}

export interface InventoryMovementRow {
  id: string;
  product_id: string;
  batch_id: string | null;
  movement_type: string;
  quantity_delta: number;
  available_before: number | null;
  available_after: number | null;
  reserved_before: number | null;
  reserved_after: number | null;
  reason: string | null;
  created_at: string;
}

export interface ProductBatchRow {
  id: string;
  product_id: string;
  batch_code: string;
  manufactured_at: string | null;
  harvested_at: string | null;
  expires_at: string | null;
  total_quantity: number;
  available_quantity: number;
  min_batch_order_qty: number | null;
  preorder_closes_at: string | null;
  inspection_status?: string;
}

export function validateBatchInput(input: {
  batchCode: string;
  totalQuantity: number;
  availableQuantity: number;
  expiresAt?: string | null;
}): string | null {
  if (!input.batchCode || input.batchCode.trim().length < 2) {
    return 'Batch code must be at least 2 characters.';
  }
  if (!Number.isInteger(input.totalQuantity) || input.totalQuantity < 0) {
    return 'Total quantity must be a non-negative integer.';
  }
  if (!Number.isInteger(input.availableQuantity) || input.availableQuantity < 0) {
    return 'Available quantity must be a non-negative integer.';
  }
  if (input.availableQuantity > input.totalQuantity) {
    return 'Available quantity cannot exceed total batch quantity.';
  }
  if (input.expiresAt) {
    const today = new Date().toISOString().slice(0, 10);
    if (input.expiresAt < today && input.availableQuantity > 0) {
      return 'Expired batch cannot have positive available quantity for sale.';
    }
  }
  return null;
}

export async function adjustSellerInventory(
  supabase: SupabaseClient,
  input: {
    productId: string;
    mode: InventoryAdjustMode;
    quantity: number;
    lowStockThreshold?: number | null;
    reason?: string | null;
  },
): Promise<ApiResult<InventoryAdjustResult>> {
  const { data, error } = await supabase.rpc('seller_adjust_inventory', {
    p_product_id: input.productId,
    p_mode: input.mode,
    p_quantity: Math.floor(input.quantity),
    p_low_stock_threshold:
      input.lowStockThreshold != null ? Math.floor(input.lowStockThreshold) : null,
    p_reason: input.reason?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as InventoryAdjustResult, error: null };
}

export async function fetchSellerInventoryMovements(
  supabase: SupabaseClient,
  productId?: string,
  limit = 40,
): Promise<ApiResult<InventoryMovementRow[]>> {
  let query = supabase
    .from('inventory_movements')
    .select(
      'id,product_id,batch_id,movement_type,quantity_delta,available_before,available_after,reserved_before,reserved_after,reason,created_at',
    )
    .order('created_at', { ascending: false })
    .limit(limit);
  if (productId) query = query.eq('product_id', productId);
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as InventoryMovementRow[], error: null };
}

export async function fetchSellerProductBatches(
  supabase: SupabaseClient,
  productId?: string,
): Promise<ApiResult<ProductBatchRow[]>> {
  let query = supabase
    .from('product_batches')
    .select(
      'id,product_id,batch_code,manufactured_at,harvested_at,expires_at,total_quantity,available_quantity,min_batch_order_qty,preorder_closes_at,inspection_status',
    )
    .order('expires_at', { ascending: true, nullsFirst: false })
    .limit(100);
  if (productId) query = query.eq('product_id', productId);
  const { data, error } = await query;
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as ProductBatchRow[], error: null };
}

export async function upsertSellerProductBatch(
  supabase: SupabaseClient,
  input: {
    productId: string;
    batchCode: string;
    totalQuantity: number;
    availableQuantity: number;
    manufacturedAt?: string | null;
    harvestedAt?: string | null;
    expiresAt?: string | null;
    minBatchOrderQty?: number | null;
    preorderClosesAt?: string | null;
  },
): Promise<ApiResult<{ ok: boolean; id: string; batch_code: string }>> {
  const err = validateBatchInput(input);
  if (err) return { data: null, error: err };

  const { data, error } = await supabase.rpc('seller_upsert_product_batch', {
    p_product_id: input.productId,
    p_batch_code: input.batchCode.trim().toUpperCase(),
    p_total_quantity: Math.floor(input.totalQuantity),
    p_available_quantity: Math.floor(input.availableQuantity),
    p_manufactured_at: input.manufacturedAt || null,
    p_harvested_at: input.harvestedAt || null,
    p_expires_at: input.expiresAt || null,
    p_min_batch_order_qty:
      input.minBatchOrderQty != null ? Math.floor(input.minBatchOrderQty) : null,
    p_preorder_closes_at: input.preorderClosesAt || null,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as { ok: boolean; id: string; batch_code: string }, error: null };
}

export async function fetchAvailableProductBatches(
  supabase: SupabaseClient,
  productId: string,
): Promise<ApiResult<ProductBatchRow[]>> {
  const { data, error } = await supabase.rpc('get_available_product_batches', {
    p_product_id: productId,
  });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as ProductBatchRow[], error: null };
}

export interface BatchAvailabilitySummary {
  totalAvailable: number;
  activeBatchCount: number;
  nearestExpiry: string | null;
  batches: ProductBatchRow[];
}

/** Client-side defense-in-depth filter matching get_available_product_batches(). */
export function summarizeBatchAvailability(
  batches: ProductBatchRow[],
  todayIso?: string,
  nowIso?: string,
): BatchAvailabilitySummary {
  const today = todayIso ?? new Date().toISOString().slice(0, 10);
  const now = nowIso ?? new Date().toISOString();
  const valid = batches.filter((b) => {
    if (!Number.isFinite(b.available_quantity) || b.available_quantity <= 0) return false;
    if (b.expires_at && b.expires_at < today) return false;
    if (b.preorder_closes_at && b.preorder_closes_at <= now) return false;
    return true;
  });
  const totalAvailable = valid.reduce((sum, b) => sum + Math.floor(b.available_quantity), 0);
  const expiries = valid
    .map((b) => b.expires_at)
    .filter((d): d is string => Boolean(d))
    .sort();
  return {
    totalAvailable,
    activeBatchCount: valid.length,
    nearestExpiry: expiries[0] ?? null,
    batches: valid,
  };
}

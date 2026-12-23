import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export interface CartProductSnapshot {
  id: string;
  seller_id: string;
  category_id: string;
  sku: string;
  name: string;
  unit_label: string;
  net_weight_kg: number;
  base_price_inr: number;
  tax_rate_percent: number;
  requires_cold_chain: boolean;
  approval_status: string;
  lifecycle_status: string;
  is_active: boolean;
}

export interface CustomerCartItemRow {
  id: string;
  cart_id: string;
  product_id: string;
  batch_id: string | null;
  quantity: number;
  created_at: string;
  updated_at: string;
  product: CartProductSnapshot | null;
}

export interface CustomerCartBundle {
  cartId: string | null;
  items: CustomerCartItemRow[];
}

export interface CheckoutPreviewGroup {
  seller_id: string;
  scope: string;
  weight_kg: number;
  requires_cold_chain: boolean;
  customer_delivery_charge_inr: number;
}

export interface CheckoutPreviewItem {
  product_id: string;
  seller_id: string;
  product_name: string;
  sku: string;
  unit_price_inr: number;
  tax_rate_percent: number;
  quantity: number;
  line_subtotal_inr: number;
  tax_inr: number;
}

export interface CheckoutPreviewResult {
  currency: 'INR';
  items_subtotal_inr: number;
  discount_inr: number;
  customer_platform_fee_inr: number;
  customer_delivery_charge_inr: number;
  tax_inr: number;
  grand_total_inr: number;
  seller_groups: CheckoutPreviewGroup[];
  items: CheckoutPreviewItem[];
}

export interface CreateOrderFromCartInput {
  deliveryAddressId: string;
  idempotencyKey: string;
  orderType?: 'standard';
  allowEquivalentReplacement?: boolean;
  notes?: string;
}

export interface CreateOrderFromCartResult {
  ok: boolean;
  idempotent: boolean;
  order_id: string;
  order_number: string;
  status: string;
  currency: 'INR';
  items_subtotal_inr: number;
  discount_inr: number;
  customer_platform_fee_inr: number;
  customer_delivery_charge_inr: number;
  tax_inr: number;
  grand_total_inr: number;
}

export interface SellerInventoryRow {
  id: string;
  product_id: string;
  seller_id: string;
  available_quantity: number;
  reserved_quantity: number;
  low_stock_threshold: number;
  updated_at: string;
}

async function resolveCurrentCustomerId(supabase: SupabaseClient): Promise<ApiResult<string>> {
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) {
    return { data: null, error: userErr?.message ?? 'Please sign in to continue.' };
  }
  const { data: cust, error: custErr } = await supabase
    .from('customers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (custErr) return { data: null, error: custErr.message };
  if (!cust?.id) return { data: null, error: 'Customer profile not found for this account.' };
  return { data: cust.id as string, error: null };
}

async function ensureCustomerCartId(supabase: SupabaseClient): Promise<ApiResult<string>> {
  const custRes = await resolveCurrentCustomerId(supabase);
  if (custRes.error || !custRes.data) return { data: null, error: custRes.error };

  const { data: existing, error: selErr } = await supabase
    .from('carts')
    .select('id')
    .eq('customer_id', custRes.data)
    .maybeSingle();
  if (selErr) return { data: null, error: selErr.message };
  if (existing?.id) return { data: existing.id as string, error: null };

  const { data: created, error: insErr } = await supabase
    .from('carts')
    .insert({ customer_id: custRes.data })
    .select('id')
    .single();
  if (insErr) return { data: null, error: insErr.message };
  return { data: created.id as string, error: null };
}

export function generateCheckoutIdempotencyKey(): string {
  if (typeof crypto !== 'undefined' && typeof crypto.randomUUID === 'function') {
    return `ord_${crypto.randomUUID().replace(/-/g, '')}`;
  }
  return `ord_${Date.now()}_${Math.random().toString(36).slice(2, 12)}`;
}

export async function fetchCustomerCart(
  supabase: SupabaseClient,
): Promise<ApiResult<CustomerCartBundle>> {
  const custRes = await resolveCurrentCustomerId(supabase);
  if (custRes.error || !custRes.data) return { data: null, error: custRes.error };

  const { data: cart, error: cartErr } = await supabase
    .from('carts')
    .select('id')
    .eq('customer_id', custRes.data)
    .maybeSingle();
  if (cartErr) return { data: null, error: cartErr.message };
  if (!cart?.id) return { data: { cartId: null, items: [] }, error: null };

  const { data: items, error: itemsErr } = await supabase
    .from('cart_items')
    .select(
      'id,cart_id,product_id,batch_id,quantity,created_at,updated_at,products(id,seller_id,category_id,sku,name,unit_label,net_weight_kg,base_price_inr,tax_rate_percent,requires_cold_chain,approval_status,lifecycle_status,is_active)',
    )
    .eq('cart_id', cart.id)
    .order('created_at', { ascending: true });
  if (itemsErr) return { data: null, error: itemsErr.message };

  const mapped: CustomerCartItemRow[] = (items ?? []).map((row) => {
    const r = row as unknown as Omit<CustomerCartItemRow, 'product'> & {
      products?: CartProductSnapshot | CartProductSnapshot[] | null;
    };
    const p = Array.isArray(r.products) ? r.products[0] ?? null : r.products ?? null;
    return {
      id: r.id,
      cart_id: r.cart_id,
      product_id: r.product_id,
      batch_id: r.batch_id,
      quantity: r.quantity,
      created_at: r.created_at,
      updated_at: r.updated_at,
      product: p,
    };
  });

  return { data: { cartId: cart.id as string, items: mapped }, error: null };
}

export async function addToCustomerCart(
  supabase: SupabaseClient,
  productId: string,
  quantity: number,
): Promise<ApiResult<{ cartItemId: string; quantity: number }>> {
  if (!productId.trim()) return { data: null, error: 'Product ID is required.' };
  if (!Number.isInteger(quantity) || quantity <= 0 || quantity > 999) {
    return { data: null, error: 'Quantity must be a whole number between 1 and 999.' };
  }

  const cartRes = await ensureCustomerCartId(supabase);
  if (cartRes.error || !cartRes.data) return { data: null, error: cartRes.error };

  const { data: existing, error: selErr } = await supabase
    .from('cart_items')
    .select('id,quantity')
    .eq('cart_id', cartRes.data)
    .eq('product_id', productId)
    .is('batch_id', null)
    .maybeSingle();
  if (selErr) return { data: null, error: selErr.message };

  if (existing?.id) {
    const nextQty = Math.min(999, Number(existing.quantity) + quantity);
    const { data: upd, error: updErr } = await supabase
      .from('cart_items')
      .update({ quantity: nextQty })
      .eq('id', existing.id)
      .select('id,quantity')
      .single();
    if (updErr) return { data: null, error: updErr.message };
    return { data: { cartItemId: upd.id as string, quantity: Number(upd.quantity) }, error: null };
  }

  const { data: ins, error: insErr } = await supabase
    .from('cart_items')
    .insert({
      cart_id: cartRes.data,
      product_id: productId,
      batch_id: null,
      quantity,
    })
    .select('id,quantity')
    .single();
  if (insErr) return { data: null, error: insErr.message };
  return { data: { cartItemId: ins.id as string, quantity: Number(ins.quantity) }, error: null };
}

export async function updateCartItemQuantity(
  supabase: SupabaseClient,
  cartItemId: string,
  quantity: number,
): Promise<ApiResult<{ cartItemId: string; quantity: number }>> {
  if (!Number.isInteger(quantity) || quantity <= 0 || quantity > 999) {
    return { data: null, error: 'Quantity must be a whole number between 1 and 999.' };
  }
  const { data, error } = await supabase
    .from('cart_items')
    .update({ quantity })
    .eq('id', cartItemId)
    .select('id,quantity')
    .single();
  if (error) return { data: null, error: error.message };
  return { data: { cartItemId: data.id as string, quantity: Number(data.quantity) }, error: null };
}

export async function removeCartItem(
  supabase: SupabaseClient,
  cartItemId: string,
): Promise<ApiResult<{ removed: true }>> {
  const { error } = await supabase.from('cart_items').delete().eq('id', cartItemId);
  if (error) return { data: null, error: error.message };
  return { data: { removed: true }, error: null };
}

/** Read-only server-calculated checkout financial summary (never sends browser prices/totals). */
export async function previewCartCheckout(
  supabase: SupabaseClient,
  deliveryAddressId: string,
): Promise<ApiResult<CheckoutPreviewResult>> {
  if (!deliveryAddressId.trim()) return { data: null, error: 'Select a delivery address first.' };
  const { data, error } = await supabase.rpc('preview_cart_checkout', {
    p_delivery_address_id: deliveryAddressId,
    p_order_type: 'standard',
  });
  if (error) return { data: null, error: error.message };
  return { data: data as CheckoutPreviewResult, error: null };
}

/** Atomic server-side standard order creation via public.create_order_from_cart RPC. */
export async function createOrderFromCart(
  supabase: SupabaseClient,
  input: CreateOrderFromCartInput,
): Promise<ApiResult<CreateOrderFromCartResult>> {
  if (!input.deliveryAddressId.trim()) {
    return { data: null, error: 'Delivery address is required.' };
  }
  const key = input.idempotencyKey.trim();
  if (key.length < 8 || key.length > 128) {
    return { data: null, error: 'Idempotency key must be between 8 and 128 characters.' };
  }
  const { data, error } = await supabase.rpc('create_order_from_cart', {
    p_delivery_address_id: input.deliveryAddressId,
    p_idempotency_key: key,
    p_order_type: 'standard',
    p_allow_equivalent_replacement: Boolean(input.allowEquivalentReplacement),
    p_notes: input.notes?.trim() || null,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as CreateOrderFromCartResult, error: null };
}

/** Seller inventory management (RLS-scoped; never updates reserved_quantity). */
export async function fetchSellerInventory(
  supabase: SupabaseClient,
): Promise<ApiResult<SellerInventoryRow[]>> {
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) return { data: null, error: userErr?.message ?? 'Sign in required.' };
  const { data: seller, error: sErr } = await supabase
    .from('sellers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (sErr) return { data: null, error: sErr.message };
  if (!seller?.id) return { data: null, error: 'No seller profile found.' };

  const { data, error } = await supabase
    .from('inventory')
    .select('id,product_id,seller_id,available_quantity,reserved_quantity,low_stock_threshold,updated_at')
    .eq('seller_id', seller.id)
    .order('updated_at', { ascending: false });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as SellerInventoryRow[], error: null };
}

export async function upsertSellerInventory(
  supabase: SupabaseClient,
  productId: string,
  availableQuantity: number,
  lowStockThreshold = 5,
): Promise<ApiResult<SellerInventoryRow>> {
  if (!Number.isInteger(availableQuantity) || availableQuantity < 0) {
    return { data: null, error: 'Available quantity must be a non-negative integer.' };
  }
  if (!Number.isInteger(lowStockThreshold) || lowStockThreshold < 0) {
    return { data: null, error: 'Low-stock threshold must be a non-negative integer.' };
  }
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) return { data: null, error: userErr?.message ?? 'Sign in required.' };
  const { data: seller, error: sErr } = await supabase
    .from('sellers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (sErr) return { data: null, error: sErr.message };
  if (!seller?.id) return { data: null, error: 'No seller profile found.' };

  const { data, error } = await supabase
    .from('inventory')
    .upsert(
      {
        product_id: productId,
        seller_id: seller.id,
        available_quantity: availableQuantity,
        low_stock_threshold: lowStockThreshold,
      },
      { onConflict: 'product_id' },
    )
    .select('id,product_id,seller_id,available_quantity,reserved_quantity,low_stock_threshold,updated_at')
    .single();
  if (error) return { data: null, error: error.message };
  return { data: data as SellerInventoryRow, error: null };
}

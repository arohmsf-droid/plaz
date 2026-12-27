import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export interface SellerProductRow {
  id: string;
  seller_id: string;
  category_id: string;
  sku: string;
  name: string;
  slug: string;
  short_description: string | null;
  description: string | null;
  unit_label: string;
  net_weight_kg: number;
  base_price_inr: number;
  mrp_inr: number | null;
  tax_rate_percent: number;
  shelf_life_days: number | null;
  requires_cold_chain: boolean;
  is_subscription_eligible: boolean;
  is_preorder_eligible: boolean;
  is_batch_order_eligible: boolean;
  origin_region: string | null;
  ingredients: string | null;
  allergens: string | null;
  storage_instructions: string | null;
  has_verified_organic_evidence: boolean;
  approval_status: string;
  lifecycle_status: string;
  is_active: boolean;
  requires_rereview: boolean;
  material_change_note: string | null;
  approved_at: string | null;
  created_at: string;
  updated_at: string;
}

export interface SellerProductInput {
  categoryId: string;
  sku: string;
  name: string;
  shortDescription?: string;
  description?: string;
  unitLabel: string;
  netWeightKg: number;
  basePriceInr: number;
  mrpInr?: number | null;
  taxRatePercent?: number;
  shelfLifeDays?: number | null;
  requiresColdChain?: boolean;
  isSubscriptionEligible?: boolean;
  isPreorderEligible?: boolean;
  isBatchOrderEligible?: boolean;
  originRegion?: string;
  ingredients?: string;
  allergens?: string;
  storageInstructions?: string;
}

export interface PublicProductRow {
  id: string;
  seller_id: string;
  category_id: string;
  sku?: string;
  name: string;
  slug: string;
  short_description: string | null;
  description: string | null;
  unit_label: string;
  net_weight_kg: number;
  base_price_inr: number;
  mrp_inr: number | null;
  tax_rate_percent: number;
  shelf_life_days: number | null;
  requires_cold_chain: boolean;
  is_subscription_eligible: boolean;
  is_preorder_eligible: boolean;
  is_batch_order_eligible: boolean;
  origin_region: string | null;
  ingredients: string | null;
  allergens: string | null;
  storage_instructions: string | null;
  has_verified_organic_evidence: boolean;
  approval_status: string;
  lifecycle_status?: string;
  is_active: boolean;
}

export function slugifyProductName(name: string, sku: string): string {
  const base = name
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 48);
  const skuPart = sku
    .toLowerCase()
    .trim()
    .replace(/[^a-z0-9]+/g, '-')
    .replace(/^-+|-+$/g, '')
    .slice(0, 20);
  return [base || 'product', skuPart].filter(Boolean).join('-');
}

const PUBLIC_PRODUCT_COLS =
  'id,seller_id,category_id,name,slug,short_description,description,unit_label,net_weight_kg,base_price_inr,mrp_inr,tax_rate_percent,shelf_life_days,requires_cold_chain,is_subscription_eligible,is_preorder_eligible,is_batch_order_eligible,origin_region,ingredients,allergens,storage_instructions,has_verified_organic_evidence,approval_status,lifecycle_status,is_active';

const SELLER_PRODUCT_COLS =
  `${PUBLIC_PRODUCT_COLS},sku,requires_rereview,material_change_note,approved_at,created_at,updated_at`;

async function resolveCurrentSellerId(supabase: SupabaseClient): Promise<ApiResult<string>> {
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) {
    return { data: null, error: userErr?.message ?? 'Sign in required.' };
  }
  const { data: seller, error: sellerErr } = await supabase
    .from('sellers')
    .select('id')
    .eq('user_id', userData.user.id)
    .maybeSingle();
  if (sellerErr) return { data: null, error: sellerErr.message };
  if (!seller?.id) return { data: null, error: 'No seller profile found for this account.' };
  return { data: seller.id as string, error: null };
}

export async function fetchSellerOwnProducts(
  supabase: SupabaseClient,
): Promise<ApiResult<SellerProductRow[]>> {
  const sellerRes = await resolveCurrentSellerId(supabase);
  if (sellerRes.error || !sellerRes.data) return { data: null, error: sellerRes.error };

  const { data, error } = await supabase
    .from('products')
    .select(SELLER_PRODUCT_COLS)
    .eq('seller_id', sellerRes.data)
    .order('updated_at', { ascending: false })
    .limit(100);

  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as SellerProductRow[], error: null };
}

export function validateSellerProductInput(input: SellerProductInput): string | null {
  if (!input.categoryId.trim()) return 'Category is required.';
  if (!input.sku.trim()) return 'SKU is required.';
  if (!input.name.trim()) return 'Product name is required.';
  if (!input.unitLabel.trim()) return 'Unit label is required.';
  if (!Number.isFinite(input.netWeightKg) || input.netWeightKg <= 0) {
    return 'Net weight (kg) must be greater than 0.';
  }
  if (!Number.isFinite(input.basePriceInr) || input.basePriceInr < 0) {
    return 'Base price cannot be negative.';
  }
  if (input.mrpInr != null && (!Number.isFinite(input.mrpInr) || input.mrpInr < input.basePriceInr)) {
    return 'MRP must be greater than or equal to base price.';
  }
  const tax = input.taxRatePercent ?? 0;
  if (!Number.isFinite(tax) || tax < 0 || tax > 100) {
    return 'Tax rate must be between 0 and 100.';
  }
  if (input.shelfLifeDays != null && (!Number.isInteger(input.shelfLifeDays) || input.shelfLifeDays <= 0)) {
    return 'Shelf life (days) must be a positive integer.';
  }
  return null;
}

/** Creates a product strictly as pending/draft/inactive (DB trigger also enforces this). */
export async function createSellerProduct(
  supabase: SupabaseClient,
  input: SellerProductInput,
): Promise<ApiResult<SellerProductRow>> {
  const err = validateSellerProductInput(input);
  if (err) return { data: null, error: err };

  const sellerRes = await resolveCurrentSellerId(supabase);
  if (sellerRes.error || !sellerRes.data) return { data: null, error: sellerRes.error };

  const payload = {
    seller_id: sellerRes.data,
    category_id: input.categoryId.trim(),
    sku: input.sku.trim().toUpperCase(),
    name: input.name.trim(),
    slug: slugifyProductName(input.name, input.sku),
    short_description: input.shortDescription?.trim() || null,
    description: input.description?.trim() || null,
    unit_label: input.unitLabel.trim(),
    net_weight_kg: input.netWeightKg,
    base_price_inr: input.basePriceInr,
    mrp_inr: input.mrpInr ?? null,
    tax_rate_percent: input.taxRatePercent ?? 0,
    shelf_life_days: input.shelfLifeDays ?? null,
    requires_cold_chain: Boolean(input.requiresColdChain),
    is_subscription_eligible: Boolean(input.isSubscriptionEligible),
    is_preorder_eligible: Boolean(input.isPreorderEligible),
    is_batch_order_eligible: Boolean(input.isBatchOrderEligible),
    origin_region: input.originRegion?.trim() || null,
    ingredients: input.ingredients?.trim() || null,
    allergens: input.allergens?.trim() || null,
    storage_instructions: input.storageInstructions?.trim() || null,
  };

  const { data, error } = await supabase
    .from('products')
    .insert(payload)
    .select(SELLER_PRODUCT_COLS)
    .single();

  if (error) return { data: null, error: error.message };
  return { data: data as SellerProductRow, error: null };
}

/** Updates only non-privileged seller fields; never modifies approval/lifecycle/organic flags. */
export async function updateSellerProduct(
  supabase: SupabaseClient,
  productId: string,
  input: SellerProductInput,
): Promise<ApiResult<SellerProductRow>> {
  const err = validateSellerProductInput(input);
  if (err) return { data: null, error: err };

  const sellerRes = await resolveCurrentSellerId(supabase);
  if (sellerRes.error || !sellerRes.data) return { data: null, error: sellerRes.error };

  const payload = {
    category_id: input.categoryId.trim(),
    sku: input.sku.trim().toUpperCase(),
    name: input.name.trim(),
    short_description: input.shortDescription?.trim() || null,
    description: input.description?.trim() || null,
    unit_label: input.unitLabel.trim(),
    net_weight_kg: input.netWeightKg,
    base_price_inr: input.basePriceInr,
    mrp_inr: input.mrpInr ?? null,
    tax_rate_percent: input.taxRatePercent ?? 0,
    shelf_life_days: input.shelfLifeDays ?? null,
    requires_cold_chain: Boolean(input.requiresColdChain),
    is_subscription_eligible: Boolean(input.isSubscriptionEligible),
    is_preorder_eligible: Boolean(input.isPreorderEligible),
    is_batch_order_eligible: Boolean(input.isBatchOrderEligible),
    origin_region: input.originRegion?.trim() || null,
    ingredients: input.ingredients?.trim() || null,
    allergens: input.allergens?.trim() || null,
    storage_instructions: input.storageInstructions?.trim() || null,
  };

  const { data, error } = await supabase
    .from('products')
    .update(payload)
    .eq('id', productId)
    .eq('seller_id', sellerRes.data)
    .select(SELLER_PRODUCT_COLS)
    .single();

  if (error) return { data: null, error: error.message };
  return { data: data as SellerProductRow, error: null };
}

export async function setSellerProductActive(
  supabase: SupabaseClient,
  productId: string,
  isActive: boolean,
): Promise<ApiResult<SellerProductRow>> {
  const sellerRes = await resolveCurrentSellerId(supabase);
  if (sellerRes.error || !sellerRes.data) return { data: null, error: sellerRes.error };

  const { data, error } = await supabase
    .from('products')
    .update({ is_active: isActive })
    .eq('id', productId)
    .eq('seller_id', sellerRes.data)
    .select(SELLER_PRODUCT_COLS)
    .single();

  if (error) return { data: null, error: error.message };
  return { data: data as SellerProductRow, error: null };
}

export async function fetchPublicProductsByCategorySlug(
  supabase: SupabaseClient,
  categorySlug: string,
): Promise<ApiResult<PublicProductRow[]>> {
  const { data: cat, error: catErr } = await supabase
    .from('product_categories')
    .select('id')
    .eq('slug', categorySlug)
    .eq('is_active', true)
    .maybeSingle();

  if (catErr) return { data: null, error: catErr.message };
  if (!cat?.id) return { data: [], error: null };

  const { data, error } = await supabase
    .from('products')
    .select(PUBLIC_PRODUCT_COLS)
    .eq('category_id', cat.id)
    .eq('approval_status', 'approved')
    .eq('is_active', true)
    .order('name', { ascending: true })
    .limit(100);

  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PublicProductRow[], error: null };
}

export type ProductReviewAction = 'approve' | 'reject' | 'rereview';

export interface ProductReviewResult {
  ok: boolean;
  product_id: string;
  action: ProductReviewAction;
  approval_status: string;
  lifecycle_status: string;
  is_active: boolean;
  requires_rereview: boolean;
  approved_by: string | null;
  approved_at: string | null;
  material_change_note: string | null;
}

/** Authorised admin/verifier atomic product review transition via public.review_product RPC. */
export async function reviewSellerProduct(
  supabase: SupabaseClient,
  productId: string,
  action: ProductReviewAction,
  note?: string,
): Promise<ApiResult<ProductReviewResult>> {
  const trimmedNote = (note ?? '').trim();
  if ((action === 'reject' || action === 'rereview') && trimmedNote.length < 5) {
    return {
      data: null,
      error: 'Provide a clear review reason (min 5 characters) before rejecting or requesting corrections.',
    };
  }
  const { data, error } = await supabase.rpc('review_product', {
    p_product_id: productId,
    p_action: action,
    p_note: trimmedNote || null,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as ProductReviewResult, error: null };
}

export async function fetchPublicProductById(
  supabase: SupabaseClient,
  productId: string,
): Promise<ApiResult<PublicProductRow>> {
  const { data, error } = await supabase
    .from('products')
    .select(PUBLIC_PRODUCT_COLS)
    .eq('id', productId)
    .eq('approval_status', 'approved')
    .eq('is_active', true)
    .maybeSingle();

  if (error) return { data: null, error: error.message };
  return { data: (data as PublicProductRow | null) ?? null, error: null };
}

export interface PublicProductFilters {
  query?: string;
  categoryId?: string;
  categorySlug?: string;
  sellerId?: string;
  minPrice?: number | null;
  maxPrice?: number | null;
  coldChainOnly?: boolean;
  availableOnly?: boolean;
}

/** Pure filter helper ensuring only approved & active products are ever returned. */
export function filterPublicProducts(
  products: readonly PublicProductRow[],
  filters: PublicProductFilters,
): PublicProductRow[] {
  const q = (filters.query ?? '').trim().toLowerCase();
  const minP =
    filters.minPrice != null && Number.isFinite(filters.minPrice) ? filters.minPrice : null;
  const maxP =
    filters.maxPrice != null && Number.isFinite(filters.maxPrice) ? filters.maxPrice : null;

  return products.filter((p) => {
    if (p.approval_status !== 'approved' || !p.is_active) return false;
    if (filters.availableOnly && p.lifecycle_status && p.lifecycle_status !== 'published') {
      return false;
    }
    if (filters.categoryId && p.category_id !== filters.categoryId) return false;
    if (filters.sellerId && p.seller_id !== filters.sellerId) return false;
    if (filters.coldChainOnly && !p.requires_cold_chain) return false;
    if (minP !== null && Number(p.base_price_inr) < minP) return false;
    if (maxP !== null && Number(p.base_price_inr) > maxP) return false;
    if (q) {
      const hay = `${p.name} ${p.short_description ?? ''} ${p.description ?? ''} ${p.origin_region ?? ''}`.toLowerCase();
      if (!hay.includes(q)) return false;
    }
    return true;
  });
}

export async function searchPublicProducts(
  supabase: SupabaseClient,
  filters: PublicProductFilters = {},
): Promise<ApiResult<PublicProductRow[]>> {
  let categoryId = filters.categoryId;
  if (!categoryId && filters.categorySlug) {
    const { data: cat, error: catErr } = await supabase
      .from('product_categories')
      .select('id')
      .eq('slug', filters.categorySlug)
      .eq('is_active', true)
      .maybeSingle();
    if (catErr) return { data: null, error: catErr.message };
    if (!cat?.id) return { data: [], error: null };
    categoryId = cat.id as string;
  }

  let query = supabase
    .from('products')
    .select(PUBLIC_PRODUCT_COLS)
    .eq('approval_status', 'approved')
    .eq('is_active', true);

  if (categoryId) query = query.eq('category_id', categoryId);
  if (filters.sellerId) query = query.eq('seller_id', filters.sellerId);
  if (filters.coldChainOnly) query = query.eq('requires_cold_chain', true);
  if (filters.minPrice != null && Number.isFinite(filters.minPrice)) {
    query = query.gte('base_price_inr', filters.minPrice);
  }
  if (filters.maxPrice != null && Number.isFinite(filters.maxPrice)) {
    query = query.lte('base_price_inr', filters.maxPrice);
  }

  const cleanKeyword = (filters.query ?? '').trim().replace(/[,%()]/g, ' ').trim();
  if (cleanKeyword) {
    query = query.or(`name.ilike.%${cleanKeyword}%,short_description.ilike.%${cleanKeyword}%`);
  }

  const { data, error } = await query.order('name', { ascending: true }).limit(100);
  if (error) return { data: null, error: error.message };
  return {
    data: filterPublicProducts((data ?? []) as PublicProductRow[], {
      ...filters,
      categoryId,
      query: undefined, // already filtered server-side (and keyword sanitized)
    }),
    error: null,
  };
}

export async function fetchPublicProductsBySellerId(
  supabase: SupabaseClient,
  sellerId: string,
): Promise<ApiResult<PublicProductRow[]>> {
  return searchPublicProducts(supabase, { sellerId, availableOnly: true });
}

export interface SellerEditableProfileInput {
  businessPhone: string;
  businessEmail: string;
  addressLine1: string;
  city: string;
  state: string;
  postalCode: string;
}

export function validateSellerEditableProfileInput(input: SellerEditableProfileInput): string | null {
  if (!input.businessEmail.trim() || !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(input.businessEmail.trim())) {
    return 'Enter a valid business email address.';
  }
  if (!input.businessPhone.trim() || input.businessPhone.trim().length < 10) {
    return 'Enter a valid business phone number.';
  }
  if (input.addressLine1.trim().length < 5) {
    return 'Business address must be at least 5 characters.';
  }
  if (input.city.trim().length < 2 || input.state.trim().length < 2) {
    return 'City and state are required.';
  }
  if (!/^\d{6}$/.test(input.postalCode.trim())) {
    return 'Postal code must be a valid 6-digit Indian PIN.';
  }
  return null;
}

/** Updates only non-KYC contact/address fields; never mutates status, KYC, slug, or payout fields. */
export async function updateSellerOwnProfile(
  supabase: SupabaseClient,
  input: SellerEditableProfileInput,
): Promise<ApiResult<SellerEditableProfileInput>> {
  const err = validateSellerEditableProfileInput(input);
  if (err) return { data: null, error: err };

  const sellerRes = await resolveCurrentSellerId(supabase);
  if (sellerRes.error || !sellerRes.data) return { data: null, error: sellerRes.error };

  const normalized: SellerEditableProfileInput = {
    businessPhone: input.businessPhone.trim(),
    businessEmail: input.businessEmail.trim(),
    addressLine1: input.addressLine1.trim(),
    city: input.city.trim(),
    state: input.state.trim(),
    postalCode: input.postalCode.trim(),
  };

  const { error } = await supabase
    .from('sellers')
    .update({
      business_phone: normalized.businessPhone,
      business_email: normalized.businessEmail,
      address_line_1: normalized.addressLine1,
      city: normalized.city,
      state: normalized.state,
      postal_code: normalized.postalCode,
    })
    .eq('id', sellerRes.data);

  if (error) return { data: null, error: error.message };
  return { data: normalized, error: null };
}

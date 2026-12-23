import type { SupabaseClient } from '@supabase/supabase-js';

export interface HubPostalCodeRow {
  id: string;
  hub_id: string;
  postal_code: string;
  is_active: boolean;
  created_at: string;
  updated_at: string;
  collection_hubs?: {
    code: string;
    name: string;
    hub_type: string;
    postal_code: string;
    is_active: boolean;
  } | null;
}

export interface ServiceableHubSummary {
  hub_id: string;
  code: string;
  name: string;
  hub_type: string;
  has_cold_storage: boolean;
  capacity_kg: number;
}

export interface PinServiceabilityResult {
  serviceable: boolean;
  reason: string | null;
  selected_origin_hub?: ServiceableHubSummary;
  selected_destination_hub?: ServiceableHubSummary;
  origin_hubs: ServiceableHubSummary[];
  destination_hubs: ServiceableHubSummary[];
}

export function isValidIndianPinCode(pin: string): boolean {
  return /^[0-9]{6}$/.test(pin.trim());
}

export async function listHubPostalCodes(
  supabase: SupabaseClient,
): Promise<{ data: HubPostalCodeRow[]; error: string | null }> {
  const { data, error } = await supabase
    .from('hub_serviceable_postal_codes')
    .select(
      'id, hub_id, postal_code, is_active, created_at, updated_at, collection_hubs(code, name, hub_type, postal_code, is_active)',
    )
    .order('postal_code', { ascending: true });

  if (error) return { data: [], error: error.message };
  return { data: (data ?? []) as unknown as HubPostalCodeRow[], error: null };
}

export async function adminUpsertHubPostalCode(
  supabase: SupabaseClient,
  input: { hubId: string; postalCode: string; isActive: boolean; reason?: string },
): Promise<{ data: Record<string, unknown> | null; error: string | null }> {
  const cleanPin = input.postalCode.trim();
  if (!isValidIndianPinCode(cleanPin)) {
    return { data: null, error: 'PIN code must be exactly 6 numeric digits.' };
  }

  const { data, error } = await supabase.rpc('admin_upsert_hub_postal_code', {
    p_hub_id: input.hubId,
    p_postal_code: cleanPin,
    p_is_active: input.isActive,
    p_reason: input.reason?.trim() || null,
  });

  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as Record<string, unknown> | null, error: null };
}

export async function checkPinServiceability(
  supabase: SupabaseClient,
  sellerPostalCode: string,
  customerPostalCode: string,
  requiresColdChain = false,
): Promise<{ data: PinServiceabilityResult | null; error: string | null }> {
  const { data, error } = await supabase.rpc('check_pin_serviceability', {
    p_seller_postal_code: sellerPostalCode.trim(),
    p_customer_postal_code: customerPostalCode.trim(),
    p_requires_cold_chain: requiresColdChain,
  });

  if (error) return { data: null, error: error.message };
  return { data: (data ?? null) as PinServiceabilityResult | null, error: null };
}

import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export type PartnerType = 'individual' | 'fleet_operator' | 'logistics_company';

export type PartnerDocType =
  | 'identity_proof'
  | 'driving_licence'
  | 'vehicle_rc'
  | 'vehicle_insurance'
  | 'address_proof'
  | 'profile_photo'
  | 'business_registration'
  | 'pan_proof'
  | 'gst_certificate'
  | 'authorised_rep_id'
  | 'business_address_proof';

export type PartnerDocScope = 'identity' | 'vehicle' | 'business' | 'address' | 'profile';

export const PARTNER_MANDATORY_DOCS: Record<PartnerType, PartnerDocType[]> = {
  individual: ['identity_proof', 'driving_licence', 'vehicle_rc', 'address_proof'],
  fleet_operator: ['business_registration', 'pan_proof', 'authorised_rep_id', 'vehicle_rc'],
  logistics_company: ['business_registration', 'pan_proof', 'authorised_rep_id', 'vehicle_rc'],
};

export interface PartnerDocumentRow {
  id: string;
  partner_id: string;
  bucket_name: string;
  document_scope: PartnerDocScope;
  document_type: PartnerDocType;
  document_number_masked: string | null;
  mime_type: string;
  file_size_bytes: number;
  scan_status: string;
  status: string;
  rejection_reason: string | null;
  replaces_document_id: string | null;
  version: number;
  created_at: string;
}

export function maskDrivingLicence(val: string | null | undefined): string | null {
  if (!val) return null;
  const clean = val.trim().toUpperCase();
  if (clean.length <= 4) return '••••';
  return `${'•'.repeat(Math.min(8, clean.length - 4))}${clean.slice(-4)}`;
}

export function getMissingPartnerDocs(
  partnerType: PartnerType,
  docs: Array<{ document_type: string; status: string; scan_status: string }>,
): PartnerDocType[] {
  const required = PARTNER_MANDATORY_DOCS[partnerType] ?? PARTNER_MANDATORY_DOCS.individual;
  return required.filter(
    (reqType) =>
      !docs.some(
        (d) => d.document_type === reqType && d.status === 'approved' && d.scan_status === 'clean',
      ),
  );
}

export async function registerDeliveryPartner(
  supabase: SupabaseClient,
  input: {
    partnerType: PartnerType;
    vehicleType: string;
    vehicleRegistration?: string;
    hasColdBox?: boolean;
    capacityKg?: number | null;
    businessName?: string;
    drivingLicence?: string;
    emergencyContact?: string;
    operatingPostalCodes?: string[];
    homeHubId?: string;
  },
): Promise<ApiResult<{ ok: boolean; partner_id: string; partner_code: string; status: string }>> {
  const { data, error } = await supabase.rpc('register_delivery_partner', {
    p_partner_type: input.partnerType,
    p_vehicle_type: input.vehicleType.trim(),
    p_vehicle_registration: input.vehicleRegistration?.trim().toUpperCase() || null,
    p_has_cold_box: Boolean(input.hasColdBox),
    p_capacity_kg: input.capacityKg ?? null,
    p_business_name: input.businessName?.trim() || null,
    p_driving_licence_masked: maskDrivingLicence(input.drivingLicence),
    p_emergency_contact: input.emergencyContact?.trim() || null,
    p_operating_postal_codes: input.operatingPostalCodes?.length
      ? input.operatingPostalCodes
      : null,
    p_home_hub_id: input.homeHubId || null,
  });
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; partner_id: string; partner_code: string; status: string },
    error: null,
  };
}

/**
 * Manages per-logical-action idempotency keys in memory without exposing PII.
 * - Retrying an identical failed/timed-out request reuses the same key.
 * - Changing action, target, note, or hub produces a new key.
 * - Clearing after a confirmed server response ensures future deliberate
 *   reviews receive a fresh key.
 */
export function createIdempotencyKeyManager(
  generate: () => string = () => crypto.randomUUID(),
) {
  const inFlight = new Map<string, string>();
  return {
    getOrCreate(signature: string): string {
      const existing = inFlight.get(signature);
      if (existing) return existing;
      const next = generate();
      inFlight.set(signature, next);
      return next;
    },
    complete(signature: string): void {
      inFlight.delete(signature);
    },
  };
}

export function validateIdempotencyKeyInput(
  raw: string | undefined,
): { ok: true; key: string | undefined } | { ok: false; error: string } {
  if (raw === undefined) return { ok: true, key: undefined };
  if (raw.trim().length === 0) {
    return { ok: false, error: 'Idempotency key must not be empty or whitespace-only.' };
  }
  if (raw !== raw.trim() || /^\s|\s$/.test(raw) || /[\x00-\x1F\x7F]/.test(raw)) {
    return {
      ok: false,
      error: 'Idempotency key must not contain leading/trailing whitespace or control characters.',
    };
  }
  if (raw.length < 8 || raw.length > 128) {
    return { ok: false, error: 'Idempotency key must be between 8 and 128 characters.' };
  }
  return { ok: true, key: raw };
}

export async function reviewPartnerDocument(
  supabase: SupabaseClient,
  input: {
    documentId: string;
    action: 'approve' | 'reject' | 'more_info';
    note?: string;
    idempotencyKey?: string;
  },
): Promise<ApiResult<{ ok: boolean; document_id: string; status: string; scan_status: string; replayed?: boolean }>> {
  const trimmed = (input.note ?? '').trim();
  if ((input.action === 'reject' || input.action === 'more_info') && trimmed.length < 5) {
    return {
      data: null,
      error: `Review note (min 5 characters) is mandatory for ${input.action}.`,
    };
  }
  const keyCheck = validateIdempotencyKeyInput(input.idempotencyKey);
  if (!keyCheck.ok) {
    return { data: null, error: keyCheck.error };
  }
  const params: Record<string, unknown> = {
    p_document_id: input.documentId,
    p_action: input.action,
    p_note: trimmed || null,
  };
  if (keyCheck.key !== undefined) {
    params.p_idempotency_key = keyCheck.key;
  }
  const { data, error } = await supabase.rpc('review_partner_document', params);
  if (error) return { data: null, error: error.message };
  return {
    data: data as { ok: boolean; document_id: string; status: string; scan_status: string; replayed?: boolean },
    error: null,
  };
}

export async function fetchPartnerDocuments(
  supabase: SupabaseClient,
  partnerIds: string[],
): Promise<ApiResult<PartnerDocumentRow[]>> {
  if (partnerIds.length === 0) return { data: [], error: null };
  // Excludes raw storage_path from browser display
  const { data, error } = await supabase
    .from('partner_documents')
    .select(
      'id,partner_id,bucket_name,document_scope,document_type,document_number_masked,mime_type,file_size_bytes,scan_status,status,rejection_reason,replaces_document_id,version,created_at',
    )
    .in('partner_id', partnerIds)
    .order('version', { ascending: false });
  if (error) return { data: null, error: error.message };
  return { data: (data ?? []) as PartnerDocumentRow[], error: null };
}

import { deliverySupabase } from './supabase';
import type { EvidenceScanStatus, EvidenceUploadResult } from '../types';

export const ALLOWED_DELIVERY_MIMES = [
  'image/jpeg',
  'image/png',
  'image/webp',
  'application/pdf',
] as const;

export const MAX_ORDER_EVIDENCE_BYTES = 8 * 1024 * 1024;

const UUID_V4_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

const GENERIC_UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function isValidUuidV4(value: string): boolean {
  return UUID_V4_REGEX.test(value.trim());
}

export function isValidUuid(value: string): boolean {
  return GENERIC_UUID_REGEX.test(value.trim());
}

/**
 * Generates a cryptographically strong RFC 4122 UUID v4 compatible with Expo / Hermes.
 * Prefers `crypto.randomUUID()`, falls back to `crypto.getRandomValues()`.
 * Fails closed instead of using weak `Math.random()`.
 */
export function generateUuidV4(): string {
  const cryptoObj = globalThis.crypto;
  if (cryptoObj && typeof cryptoObj.randomUUID === 'function') {
    return cryptoObj.randomUUID();
  }
  if (cryptoObj && typeof cryptoObj.getRandomValues === 'function') {
    const bytes = new Uint8Array(16);
    cryptoObj.getRandomValues(bytes);
    bytes[6] = (bytes[6] & 0x0f) | 0x40; // Version 4
    bytes[8] = (bytes[8] & 0x3f) | 0x80; // Variant 10
    const hex = Array.from(bytes, (b) => b.toString(16).padStart(2, '0')).join('');
    return `${hex.slice(0, 8)}-${hex.slice(8, 12)}-${hex.slice(12, 16)}-${hex.slice(16, 20)}-${hex.slice(20)}`;
  }
  throw new Error('Secure CSPRNG unavailable. Install expo-crypto or enable Web Crypto.');
}

export function buildOrderEvidencePath(
  orderId: string,
  stage: 'packing' | 'dispatch' | 'hub_receiving' | 'delivery_pod' | 'damage',
  evidenceId: string,
  ext: 'jpg' | 'png' | 'webp' | 'pdf',
): string {
  return `${orderId}/${stage}/${evidenceId}.${ext}`;
}

export function validateDeliveryEvidenceMeta(params: {
  orderId: string;
  evidenceId: string;
  mimeType: string;
  sizeBytes: number;
}): { ok: boolean; error?: string } {
  if (!isValidUuid(params.orderId)) {
    return { ok: false, error: 'Order ID must be a valid UUID.' };
  }
  if (!isValidUuidV4(params.evidenceId)) {
    return { ok: false, error: 'Evidence ID must be a valid RFC 4122 UUID v4.' };
  }
  if (params.mimeType.startsWith('video/')) {
    return { ok: false, error: 'Video uploads are not supported. Use JPEG, PNG, WebP, or PDF.' };
  }
  if (!ALLOWED_DELIVERY_MIMES.includes(params.mimeType as (typeof ALLOWED_DELIVERY_MIMES)[number])) {
    return { ok: false, error: 'Unsupported file type.' };
  }
  if (params.sizeBytes <= 0 || params.sizeBytes > MAX_ORDER_EVIDENCE_BYTES) {
    return { ok: false, error: 'File must be between 1 byte and 8 MB.' };
  }
  return { ok: true };
}

/**
 * Normalizes `media-validate-upload` response status strictly (fail-closed).
 * Backend contract returns `clean`, `quarantined`, or `scan_failed` (plus `checksum`).
 */
export function resolveEvidenceScanStatus(
  scanData: { scanStatus?: unknown } | null | undefined,
  scanErr: unknown,
): EvidenceScanStatus {
  const raw = typeof scanData?.scanStatus === 'string' ? scanData.scanStatus.trim() : '';
  if (raw === 'quarantined') return 'quarantined';
  if (scanErr) {
    // Handle HTTP 422 quarantined responses where supabase.functions.invoke puts error payload in scanErr
    const errObj = scanErr as { status?: number; context?: { status?: number }; message?: string } | null;
    const status = errObj?.status ?? errObj?.context?.status;
    if (status === 422 || /quarantin/i.test(errObj?.message ?? '')) {
      return 'quarantined';
    }
    return 'scan_failed';
  }
  if (raw === 'clean' || raw === 'scan_failed' || raw === 'pending') return raw;
  return 'scan_failed';
}

/**
 * Uploads evidence to private `order-evidence` bucket, inserts the `public.order_evidence`
 * row FIRST with `scan_status: 'pending'` (so the server-side Edge Function can update it),
 * then invokes fail-closed `media-validate-upload` (ClamAV).
 *
 * Retries with the same `evidenceId` and `storage_path` are idempotent and will not
 * insert duplicate rows. Returns `ok: true` ONLY when the server confirms `clean`.
 */
export async function uploadDeliveryEvidence(params: {
  orderId: string;
  shipmentId?: string;
  assignmentId?: string;
  uploadedBy: string;
  stage: 'hub_receiving' | 'delivery_pod' | 'damage';
  evidenceId: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
  notes?: string;
}): Promise<EvidenceUploadResult> {
  const metaCheck = validateDeliveryEvidenceMeta(params);
  if (!metaCheck.ok) {
    return { ok: false, message: metaCheck.error ?? 'Invalid evidence metadata.' };
  }
  if (!isValidUuid(params.uploadedBy)) {
    return { ok: false, message: 'Authenticated uploader user ID is required.' };
  }
  if (!deliverySupabase) {
    return {
      ok: false,
      message: 'Configure EXPO_PUBLIC_SUPABASE_URL & EXPO_PUBLIC_SUPABASE_ANON_KEY to upload.',
    };
  }

  const ext =
    params.mimeType === 'application/pdf'
      ? 'pdf'
      : params.mimeType === 'image/png'
        ? 'png'
        : params.mimeType === 'image/webp'
          ? 'webp'
          : 'jpg';
  const path = buildOrderEvidencePath(params.orderId, params.stage, params.evidenceId, ext);
  let uploadPayload: Uint8Array | Blob;
  try {
    const fileRes = await fetch(params.uri);
    if (fileRes.ok === false) {
      return { ok: false, message: `Unable to read captured file (HTTP ${fileRes.status}).` };
    }
    if (typeof fileRes.arrayBuffer === 'function') {
      const bytes = new Uint8Array(await fileRes.arrayBuffer());
      if (bytes.byteLength === 0) {
        return { ok: false, message: 'Captured file is empty (0 bytes).' };
      }
      uploadPayload = bytes;
    } else {
      uploadPayload = await fileRes.blob();
    }
  } catch (readErr) {
    return {
      ok: false,
      message: readErr instanceof Error ? readErr.message : 'Failed to read captured file bytes.',
    };
  }

  const { error: upErr } = await deliverySupabase.storage
    .from('order-evidence')
    .upload(path, uploadPayload, { contentType: params.mimeType, upsert: false });

  // Allow idempotent retry if the exact object already exists; fail on any other upload error.
  const isDuplicateObject =
    Boolean(upErr?.message) && /already exists|duplicate/i.test(upErr?.message ?? '');
  if (upErr && !isDuplicateObject) {
    return { ok: false, message: upErr.message };
  }

  // Insert metadata row BEFORE invoking media-validate-upload so the Edge Function's
  // service-role UPDATE (`WHERE storage_path = path`) persists scan_status & sha256_checksum.
  const { error: rowErr } = await deliverySupabase.from('order_evidence').insert({
    id: params.evidenceId,
    order_id: params.orderId.trim(),
    shipment_id: params.shipmentId ?? null,
    assignment_id: params.assignmentId ?? null,
    stage: params.stage,
    bucket_name: 'order-evidence',
    storage_path: path,
    mime_type: params.mimeType,
    file_size_bytes: params.sizeBytes,
    sha256_checksum: null,
    scan_status: 'pending',
    notes: params.notes?.trim() || null,
    customer_visible: params.stage === 'delivery_pod',
    uploaded_by: params.uploadedBy,
  });

  if (rowErr) {
    const isDuplicateRow =
      rowErr.code === '23505' || /duplicate key|already exists/i.test(rowErr.message);
    if (!isDuplicateRow) {
      // Remove orphaned object we just uploaded (best effort).
      if (!isDuplicateObject) {
        await deliverySupabase.storage.from('order-evidence').remove([path]);
      }
      return {
        ok: false,
        storagePath: path,
        scanStatus: 'pending',
        message: `Metadata insert failed before validation: ${rowErr.message}`,
      };
    }

    // Verify existing row matches the caller/order/path before re-running validation.
    const { data: existing, error: fetchErr } = await deliverySupabase
      .from('order_evidence')
      .select('id, order_id, storage_path, uploaded_by')
      .eq('id', params.evidenceId)
      .maybeSingle();

    if (
      fetchErr ||
      !existing ||
      existing.order_id !== params.orderId.trim() ||
      existing.storage_path !== path ||
      existing.uploaded_by !== params.uploadedBy
    ) {
      return {
        ok: false,
        storagePath: path,
        message: 'Duplicate evidence ID conflict: existing record does not match this upload.',
      };
    }
  }

  const { data: scanData, error: scanErr } = await deliverySupabase.functions.invoke(
    'media-validate-upload',
    { body: { bucket: 'order-evidence', path, expectedMime: params.mimeType } },
  );

  // Fail closed: map strictly against backend contract (`clean` | `quarantined` | `scan_failed`).
  const scanStatus = resolveEvidenceScanStatus(scanData, scanErr);
  const sha256Checksum =
    typeof scanData?.checksum === 'string'
      ? scanData.checksum
      : typeof scanData?.sha256Checksum === 'string'
        ? scanData.sha256Checksum
        : null;

  const reason =
    typeof scanData?.reason === 'string' && scanData.reason.trim()
      ? scanData.reason.trim()
      : typeof scanData?.error === 'string' && scanData.error.trim()
        ? scanData.error.trim()
        : scanErr && typeof scanErr === 'object' && 'message' in scanErr
          ? String((scanErr as { message: unknown }).message)
          : '';

  return {
    ok: scanStatus === 'clean',
    evidenceId: params.evidenceId,
    storagePath: path,
    scanStatus,
    sha256Checksum,
    message:
      scanStatus === 'clean'
        ? 'Evidence uploaded, scanned clean, and saved.'
        : scanStatus === 'quarantined'
          ? `Evidence quarantined and blocked${reason ? `: ${reason}` : '.'}`
          : scanStatus === 'scan_failed'
            ? `Evidence scan failed closed. POD submission blocked until clean scan${reason ? `: ${reason}` : '.'}`
            : 'Evidence uploaded (scan pending). POD submission requires clean scan.',
  };
}

import { deliverySupabase } from './supabase';

export const ALLOWED_DELIVERY_MIMES = [
  'image/jpeg',
  'image/png',
  'image/webp',
  'application/pdf',
] as const;

export const MAX_ORDER_EVIDENCE_BYTES = 8 * 1024 * 1024;

const UUID_V4_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isValidUuidV4(value: string): boolean {
  return UUID_V4_REGEX.test(value.trim());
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

export async function uploadDeliveryEvidence(params: {
  orderId: string;
  assignmentId?: string;
  stage: 'hub_receiving' | 'delivery_pod' | 'damage';
  evidenceId: string;
  uri: string;
  mimeType: string;
  sizeBytes: number;
}): Promise<{ ok: boolean; message: string }> {
  if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(params.orderId.trim())) {
    return { ok: false, message: 'Order ID must be a valid UUID.' };
  }
  if (!isValidUuidV4(params.evidenceId)) {
    return { ok: false, message: 'Evidence ID must be a valid RFC 4122 UUID v4.' };
  }
  if (params.mimeType.startsWith('video/')) {
    return { ok: false, message: 'Video uploads are not supported. Use JPEG, PNG, WebP, or PDF.' };
  }
  if (!ALLOWED_DELIVERY_MIMES.includes(params.mimeType as (typeof ALLOWED_DELIVERY_MIMES)[number])) {
    return { ok: false, message: 'Unsupported file type.' };
  }
  if (params.sizeBytes <= 0 || params.sizeBytes > MAX_ORDER_EVIDENCE_BYTES) {
    return { ok: false, message: 'File must be between 1 byte and 8 MB.' };
  }
  if (!deliverySupabase) {
    return {
      ok: false,
      message: 'Configure EXPO_PUBLIC_SUPABASE_URL & EXPO_PUBLIC_SUPABASE_ANON_KEY to upload.',
    };
  }

  const ext = params.mimeType === 'application/pdf' ? 'pdf' : params.mimeType === 'image/png' ? 'png' : params.mimeType === 'image/webp' ? 'webp' : 'jpg';
  const path = buildOrderEvidencePath(params.orderId, params.stage, params.evidenceId, ext);
  const blob = await (await fetch(params.uri)).blob();

  const { error: upErr } = await deliverySupabase.storage
    .from('order-evidence')
    .upload(path, blob, { contentType: params.mimeType, upsert: false });

  if (upErr) return { ok: false, message: upErr.message };

  const { data: scanData } = await deliverySupabase.functions.invoke('media-validate-upload', {
    body: { bucket: 'order-evidence', path, expectedMime: params.mimeType },
  });

  return {
    ok: true,
    message: `Uploaded to order-evidence (scan status: ${scanData?.scanStatus ?? 'pending'}).`,
  };
}

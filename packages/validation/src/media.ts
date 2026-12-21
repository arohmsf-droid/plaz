import { z } from 'zod';
import {
  ALLOWED_DOCUMENT_MIME_TYPES,
  ALLOWED_IMAGE_MIME_TYPES,
  MEDIA_SIZE_LIMITS_BYTES,
  type DisclosureSourceScope,
  type MediaScanStatus,
  type OrderEvidenceStage,
  type SellerMediaCategory,
} from '@plaz/types';

export type AllowedExtension = 'jpg' | 'jpeg' | 'png' | 'webp' | 'pdf';

const EXTENSION_BY_MIME: Record<string, AllowedExtension> = {
  'image/jpeg': 'jpg',
  'image/png': 'png',
  'image/webp': 'webp',
  'application/pdf': 'pdf',
};

const UUID_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

const UUID_V4_REGEX =
  /^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isValidUuid(value: string): boolean {
  return UUID_REGEX.test(value.trim());
}

export function isValidUuidV4(value: string): boolean {
  return UUID_V4_REGEX.test(value.trim());
}

/** Rejects video uploads, spoofed double extensions, and non-image/non-PDF types. */
export function resolveSafeExtension(
  fileName: string,
  mimeType: string,
  allowPdf: boolean,
): { ok: true; ext: AllowedExtension } | { ok: false; error: string } {
  const lowerName = fileName.trim().toLowerCase();
  const normalizedMime = mimeType.trim().toLowerCase();

  if (normalizedMime.startsWith('video/') || /\.(mp4|mov|avi|mkv|webm|flv|wmv)$/.test(lowerName)) {
    return { ok: false, error: 'Video uploads are not supported. Use JPG, PNG, WebP, or PDF only.' };
  }

  const allowedMimes: readonly string[] = allowPdf
    ? ALLOWED_DOCUMENT_MIME_TYPES
    : ALLOWED_IMAGE_MIME_TYPES;

  if (!allowedMimes.includes(normalizedMime)) {
    return {
      ok: false,
      error: allowPdf
        ? 'Only JPEG, PNG, WebP images and PDF documents are allowed.'
        : 'Only JPEG, PNG, and WebP images are allowed.',
    };
  }

  const ext = EXTENSION_BY_MIME[normalizedMime];
  if (!ext) {
    return { ok: false, error: 'Unsupported MIME type.' };
  }

  // Detect suspicious double-extension filenames like "cert.pdf.exe" or "img.php.jpg"
  const parts = lowerName.split('.');
  if (parts.length > 2) {
    const forbidden = ['exe', 'sh', 'bat', 'js', 'php', 'py', 'html', 'svg', 'zip'];
    if (parts.slice(1, -1).some((p) => forbidden.includes(p))) {
      return { ok: false, error: 'Suspicious multi-extension filename rejected.' };
    }
  }

  return { ok: true, ext };
}

/**
 * Inspects file header magic bytes to reject spoofed MIME types and hidden video/executables.
 */
export function detectMimeFromMagicBytes(bytes: Uint8Array): string | null {
  if (bytes.length >= 3 && bytes[0] === 0xff && bytes[1] === 0xd8 && bytes[2] === 0xff) {
    return 'image/jpeg';
  }
  if (
    bytes.length >= 8 &&
    bytes[0] === 0x89 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x4e &&
    bytes[3] === 0x47 &&
    bytes[4] === 0x0d &&
    bytes[5] === 0x0a &&
    bytes[6] === 0x1a &&
    bytes[7] === 0x0a
  ) {
    return 'image/png';
  }
  if (
    bytes.length >= 12 &&
    bytes[0] === 0x52 &&
    bytes[1] === 0x49 &&
    bytes[2] === 0x46 &&
    bytes[3] === 0x46 &&
    bytes[8] === 0x57 &&
    bytes[9] === 0x45 &&
    bytes[10] === 0x42 &&
    bytes[11] === 0x50
  ) {
    return 'image/webp';
  }
  if (
    bytes.length >= 5 &&
    bytes[0] === 0x25 &&
    bytes[1] === 0x50 &&
    bytes[2] === 0x44 &&
    bytes[3] === 0x46 &&
    bytes[4] === 0x2d
  ) {
    return 'application/pdf';
  }
  return null;
}

export function validateFileSizeAndType(params: {
  fileName: string;
  mimeType: string;
  sizeBytes: number;
  maxBytes: number;
  allowPdf: boolean;
}): { ok: true; ext: AllowedExtension } | { ok: false; error: string } {
  if (params.sizeBytes <= 0) {
    return { ok: false, error: 'File is empty.' };
  }
  if (params.sizeBytes > params.maxBytes) {
    const mb = (params.maxBytes / (1024 * 1024)).toFixed(0);
    return { ok: false, error: `File exceeds the maximum allowed size of ${mb} MB.` };
  }
  return resolveSafeExtension(params.fileName, params.mimeType, params.allowPdf);
}

/** UUID-only storage path builders — NEVER embeds raw user filenames. */
export const mediaPathBuilders = {
  productStaging(sellerId: string, productId: string, imageId: string, ext: AllowedExtension) {
    return `${sellerId}/${productId}/${imageId}.${ext}`;
  },
  productPublished(productId: string, imageId: string, isThumb = false) {
    return isThumb ? `${productId}/${imageId}_thumb.webp` : `${productId}/${imageId}.webp`;
  },
  sellerMedia(sellerId: string, category: SellerMediaCategory, mediaId: string, ext: AllowedExtension) {
    return `${sellerId}/${category}/${mediaId}.${ext}`;
  },
  identityDocument(sellerId: string, docId: string, ext: AllowedExtension) {
    return `${sellerId}/${docId}.${ext}`;
  },
  verificationSellerDoc(sellerId: string, docId: string, ext: AllowedExtension) {
    return `${sellerId}/originals/seller_docs/${docId}.${ext}`;
  },
  verificationInspection(sellerId: string, inspectionId: string, ext: AllowedExtension) {
    return `${sellerId}/originals/inspections/${inspectionId}.${ext}`;
  },
  customerDisclosure(sellerId: string, disclosureId: string, ext: AllowedExtension) {
    return `${sellerId}/disclosures/${disclosureId}.${ext}`;
  },
  orderEvidence(orderId: string, stage: OrderEvidenceStage, evidenceId: string, ext: AllowedExtension) {
    return `${orderId}/${stage}/${evidenceId}.${ext}`;
  },
};

export function isSafeStoragePath(path: string): boolean {
  if (!path || path.includes('..') || path.includes('\\') || path.startsWith('/') || /\s/.test(path)) {
    return false;
  }
  return /^[0-9a-fA-F-]+\/(?:[a-z0-9_]+\/)*[0-9a-fA-F-]+\.(jpg|jpeg|png|webp|pdf)$/.test(path);
}

/** Fail-closed helper: blocks access unless malware scan explicitly passed (`clean`). */
export function canAccessScannedFile(scanStatus: MediaScanStatus): boolean {
  return scanStatus === 'clean';
}

export const disclosureScopeSchema = z
  .object({
    sourceTable: z.enum(['seller_documents', 'lab_reports', 'quality_inspections', 'seller_media']),
    sourceScope: z.enum([
      'seller_premises_fssai',
      'product_lab_report',
      'batch_lab_report',
      'organic_cert_scope',
      'farm_inspection',
      'facility_hygiene',
      'other_verification',
    ]),
    sellerId: z.string().uuid(),
    productId: z.string().uuid().nullable().optional(),
    batchId: z.string().uuid().nullable().optional(),
    facilityId: z.string().uuid().nullable().optional(),
    documentScope: z.enum(['identity', 'regulatory', 'farm_production', 'private_legal']).optional(),
  })
  .superRefine((val, ctx) => {
    if (val.documentScope === 'identity' || val.documentScope === 'private_legal') {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: 'Identity and private legal documents may never be disclosed to customers.',
      });
    }
    const validPairs: Record<string, DisclosureSourceScope[]> = {
      seller_documents: ['seller_premises_fssai', 'organic_cert_scope', 'other_verification'],
      lab_reports: ['product_lab_report', 'batch_lab_report'],
      quality_inspections: ['farm_inspection', 'facility_hygiene'],
      seller_media: ['facility_hygiene', 'other_verification'],
    };
    if (!validPairs[val.sourceTable]?.includes(val.sourceScope)) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: `Invalid source_scope "${val.sourceScope}" for table "${val.sourceTable}".`,
      });
    }
    if (val.sourceScope === 'seller_premises_fssai' && (val.productId || val.batchId)) {
      ctx.addIssue({
        code: z.ZodIssueCode.custom,
        message: 'FSSAI licence must be seller/premises-scoped, never product or batch.',
      });
    }
  });

export const mediaUploadLimitMap = {
  'product-media-staging': MEDIA_SIZE_LIMITS_BYTES.productImageRaw,
  'seller-media': MEDIA_SIZE_LIMITS_BYTES.sellerMedia,
  'verification-documents': MEDIA_SIZE_LIMITS_BYTES.verificationDocument,
  'identity-documents': MEDIA_SIZE_LIMITS_BYTES.identityDocument,
  'order-evidence': MEDIA_SIZE_LIMITS_BYTES.orderEvidence,
} as const;

/**
 * PLAZ Six-Bucket Media, Document & Verification Transparency Types.
 * Scope: Images (JPEG/PNG/WebP) and PDF documents only. Zero video support.
 */
export const PLAZ_STORAGE_BUCKETS = {
  PRODUCT_MEDIA_STAGING: 'product-media-staging',
  PRODUCT_IMAGES: 'product-images',
  SELLER_MEDIA: 'seller-media',
  VERIFICATION_DOCUMENTS: 'verification-documents',
  IDENTITY_DOCUMENTS: 'identity-documents',
  ORDER_EVIDENCE: 'order-evidence',
} as const;

export type PlazStorageBucket =
  (typeof PLAZ_STORAGE_BUCKETS)[keyof typeof PLAZ_STORAGE_BUCKETS];

export const ALLOWED_IMAGE_MIME_TYPES = [
  'image/jpeg',
  'image/png',
  'image/webp',
] as const;

export const ALLOWED_DOCUMENT_MIME_TYPES = [
  'application/pdf',
  'image/jpeg',
  'image/png',
  'image/webp',
] as const;

export const MEDIA_SIZE_LIMITS_BYTES = {
  productImageRaw: 5 * 1024 * 1024,
  productImageCompressedTarget: 3 * 1024 * 1024,
  sellerMedia: 5 * 1024 * 1024,
  verificationDocument: 15 * 1024 * 1024,
  identityDocument: 10 * 1024 * 1024,
  orderEvidence: 8 * 1024 * 1024,
} as const;

export const MEDIA_DIMENSION_TARGETS_PX = {
  productDisplayMax: 1600,
  thumbnailMax: 400,
  sellerStorefrontMax: 1920,
} as const;

export type MediaScanStatus = 'pending' | 'clean' | 'quarantined' | 'scan_failed';

export type MediaReviewStatus =
  | 'pending'
  | 'under_review'
  | 'approved'
  | 'rejected'
  | 'more_info_requested'
  | 'superseded'
  | 'expired'
  | 'revoked';

export type DisclosureStatus =
  | 'not_requested'
  | 'pending_redaction'
  | 'pending_approval'
  | 'approved'
  | 'published'
  | 'revoked'
  | 'expired'
  | 'historical';

export type SellerMediaCategory =
  | 'profile'
  | 'storefront'
  | 'farm'
  | 'crop_cultivation'
  | 'livestock_dairy'
  | 'production_unit'
  | 'kitchen'
  | 'machinery'
  | 'hygiene_sanitation'
  | 'packaging_storage'
  | 'inspection';

export type OrderEvidenceStage =
  | 'packing'
  | 'dispatch'
  | 'hub_receiving'
  | 'delivery_pod'
  | 'damage'
  | 'complaint'
  | 'return_refund';

export type DisclosureSourceScope =
  | 'seller_premises_fssai'
  | 'product_lab_report'
  | 'batch_lab_report'
  | 'organic_cert_scope'
  | 'farm_inspection'
  | 'facility_hygiene'
  | 'other_verification';

export type DocumentScope =
  | 'identity'
  | 'regulatory'
  | 'farm_production'
  | 'private_legal';

export type LegalRestrictionStatus =
  | 'none'
  | 'restricted'
  | 'erased_legal_order';

/** Accurate customer-facing scope disclaimers (never overclaim what evidence proves). */
export const DISCLOSURE_SCOPE_DISCLAIMERS: Record<DisclosureSourceScope, string> = {
  seller_premises_fssai:
    'FSSAI licence verifies registration/licensing of the named seller business/premises only. It does not prove laboratory testing of individual products or batches.',
  product_lab_report:
    'Third-party laboratory report applies strictly to the named product and tested parameters as of the reported date.',
  batch_lab_report:
    'Third-party laboratory report applies strictly to the referenced batch/lot and sample collected.',
  organic_cert_scope:
    'Organic certificate applies only to the stated certification scope and validity period. It is separate from the Gold tag.',
  farm_inspection:
    'Farm inspection report reflects conditions observed at the linked farm facility on the inspection date.',
  facility_hygiene:
    'Facility hygiene report reflects handling and sanitation conditions observed at the linked facility.',
  other_verification:
    'Supporting verification record reviewed by PLAZ within its stated scope and validity period.',
};

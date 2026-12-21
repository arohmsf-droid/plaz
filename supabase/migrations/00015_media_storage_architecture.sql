-- =============================================================================
-- PLAZ Migration 00015: Complete Six-Bucket Media, Document & Verification
-- Transparency Architecture (Additive — Zero Changes to 00001-00014)
--
-- Scope: Images (JPEG/PNG/WebP) & PDF documents only. ZERO video support.
-- Option A: 6 active canonical buckets + safe retirement of 4 legacy 00010
-- buckets with legacy_storage_inventory tracking (no silent loss/deletion).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Enums
-- -----------------------------------------------------------------------------
CREATE TYPE public.media_scan_status AS ENUM ('pending', 'clean', 'quarantined', 'scan_failed');

CREATE TYPE public.media_review_status AS ENUM (
  'pending', 'under_review', 'approved', 'rejected',
  'more_info_requested', 'superseded', 'expired', 'revoked'
);

CREATE TYPE public.disclosure_status AS ENUM (
  'not_requested', 'pending_redaction', 'pending_approval',
  'approved', 'published', 'revoked', 'expired', 'historical'
);

CREATE TYPE public.seller_media_category AS ENUM (
  'profile', 'storefront', 'farm', 'crop_cultivation', 'livestock_dairy',
  'production_unit', 'kitchen', 'machinery', 'hygiene_sanitation',
  'packaging_storage', 'inspection'
);

CREATE TYPE public.order_evidence_stage AS ENUM (
  'packing', 'dispatch', 'hub_receiving', 'delivery_pod',
  'damage', 'complaint', 'return_refund'
);

CREATE TYPE public.disclosure_source_scope AS ENUM (
  'seller_premises_fssai', 'product_lab_report', 'batch_lab_report',
  'organic_cert_scope', 'farm_inspection', 'facility_hygiene', 'other_verification'
);

CREATE TYPE public.legal_restriction_status AS ENUM (
  'none', 'restricted', 'erased_legal_order'
);

-- -----------------------------------------------------------------------------
-- 2. Seller Farms & Facilities (composite UNIQUE (id, seller_id) guarantees ownership)
-- -----------------------------------------------------------------------------
CREATE TABLE public.seller_facilities (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  facility_type TEXT NOT NULL CHECK (
    facility_type IN ('farm', 'kitchen', 'production_unit', 'dairy_unit', 'slaughterhouse', 'storage', 'packaging')
  ),
  name TEXT NOT NULL,
  address_line_1 TEXT NOT NULL,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  location GEOGRAPHY(POINT, 4326),
  registration_number TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (id, seller_id)
);
CREATE INDEX idx_seller_facilities_seller ON public.seller_facilities(seller_id);
ALTER TABLE public.seller_facilities ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 3. Legacy Storage Inventory (Safeguard #1: preserves & tracks existing objects)
-- -----------------------------------------------------------------------------
CREATE TABLE public.legacy_storage_inventory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  bucket_id TEXT NOT NULL,
  object_name TEXT NOT NULL,
  owner_seller_id UUID REFERENCES public.sellers(id) ON DELETE RESTRICT,
  owner_partner_id UUID REFERENCES public.delivery_partners(id) ON DELETE RESTRICT,
  migrated_to_bucket TEXT,
  migrated_to_path TEXT,
  status TEXT NOT NULL DEFAULT 'preserved_readonly'
    CHECK (status IN ('preserved_readonly', 'migrated', 'verified_empty_retired')),
  recorded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (bucket_id, object_name)
);
ALTER TABLE public.legacy_storage_inventory ENABLE ROW LEVEL SECURITY;

-- Backfill snapshot of any pre-existing objects in legacy 00010 buckets (no-op on fresh DB)
INSERT INTO public.legacy_storage_inventory (bucket_id, object_name, owner_seller_id, owner_partner_id)
SELECT
  o.bucket_id,
  o.name,
  CASE
    WHEN o.bucket_id IN ('seller-kyc-docs', 'lab-reports', 'inspection-evidence')
         AND (storage.foldername(o.name))[1] ~ '^[0-9a-f-]{36}$'
         AND EXISTS (SELECT 1 FROM public.sellers s WHERE s.id = ((storage.foldername(o.name))[1])::UUID)
    THEN ((storage.foldername(o.name))[1])::UUID
    ELSE NULL
  END,
  CASE
    WHEN o.bucket_id = 'proof-of-delivery'
         AND (storage.foldername(o.name))[1] ~ '^[0-9a-f-]{36}$'
         AND EXISTS (SELECT 1 FROM public.delivery_partners dp WHERE dp.id = ((storage.foldername(o.name))[1])::UUID)
    THEN ((storage.foldername(o.name))[1])::UUID
    ELSE NULL
  END
FROM storage.objects o
WHERE o.bucket_id IN ('seller-kyc-docs', 'lab-reports', 'inspection-evidence', 'proof-of-delivery')
ON CONFLICT (bucket_id, object_name) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 4. Extend Existing Domain Tables (path enforcement via triggers so legacy
--    rows allow unrelated UPDATEs while ALL new/path-edited rows stay strict!)
-- -----------------------------------------------------------------------------
ALTER TABLE public.seller_documents
  ADD COLUMN IF NOT EXISTS bucket_name TEXT NOT NULL DEFAULT 'verification-documents',
  ADD COLUMN IF NOT EXISTS document_scope TEXT NOT NULL DEFAULT 'regulatory'
    CHECK (document_scope IN ('identity', 'regulatory', 'farm_production', 'private_legal')),
  ADD COLUMN IF NOT EXISTS facility_id UUID,
  ADD COLUMN IF NOT EXISTS premises_label TEXT,
  ADD COLUMN IF NOT EXISTS certification_scope TEXT,
  ADD COLUMN IF NOT EXISTS issuing_authority TEXT,
  ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  ADD COLUMN IF NOT EXISTS replaces_document_id UUID REFERENCES public.seller_documents(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS uploaded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS sha256_checksum TEXT,
  ADD COLUMN IF NOT EXISTS scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ,
  ADD CONSTRAINT fk_seller_docs_facility_owner
    FOREIGN KEY (facility_id, seller_id) REFERENCES public.seller_facilities(id, seller_id) ON DELETE RESTRICT;

ALTER TABLE public.lab_reports
  ADD COLUMN IF NOT EXISTS bucket_name TEXT NOT NULL DEFAULT 'verification-documents',
  ADD COLUMN IF NOT EXISTS sample_id_label TEXT,
  ADD COLUMN IF NOT EXISTS mime_type TEXT CHECK (mime_type IS NULL OR mime_type IN ('application/pdf', 'image/jpeg', 'image/png', 'image/webp')),
  ADD COLUMN IF NOT EXISTS file_size_bytes BIGINT CHECK (file_size_bytes IS NULL OR file_size_bytes > 0),
  ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  ADD COLUMN IF NOT EXISTS replaces_report_id UUID REFERENCES public.lab_reports(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS uploaded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS sha256_checksum TEXT,
  ADD COLUMN IF NOT EXISTS scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ;

ALTER TABLE public.quality_inspections
  ADD COLUMN IF NOT EXISTS facility_id UUID,
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ,
  ADD CONSTRAINT fk_inspections_facility_owner
    FOREIGN KEY (facility_id, seller_id) REFERENCES public.seller_facilities(id, seller_id) ON DELETE RESTRICT;

ALTER TABLE public.product_images
  ADD COLUMN IF NOT EXISTS staging_bucket TEXT NOT NULL DEFAULT 'product-media-staging',
  ADD COLUMN IF NOT EXISTS staging_path TEXT,
  ADD COLUMN IF NOT EXISTS published_bucket TEXT,
  ADD COLUMN IF NOT EXISTS published_path TEXT,
  ADD COLUMN IF NOT EXISTS thumbnail_path TEXT,
  ADD COLUMN IF NOT EXISTS image_role TEXT NOT NULL DEFAULT 'gallery'
    CHECK (image_role IN ('gallery', 'packaging_label', 'verification')),
  ADD COLUMN IF NOT EXISTS mime_type TEXT CHECK (mime_type IS NULL OR mime_type IN ('image/jpeg', 'image/png', 'image/webp')),
  ADD COLUMN IF NOT EXISTS file_size_bytes BIGINT CHECK (file_size_bytes IS NULL OR file_size_bytes > 0),
  ADD COLUMN IF NOT EXISTS width_px INTEGER CHECK (width_px IS NULL OR width_px > 0),
  ADD COLUMN IF NOT EXISTS height_px INTEGER CHECK (height_px IS NULL OR height_px > 0),
  ADD COLUMN IF NOT EXISTS sha256_checksum TEXT,
  ADD COLUMN IF NOT EXISTS scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS review_status public.media_review_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS uploaded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS rejection_reason TEXT,
  ADD COLUMN IF NOT EXISTS published_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  ADD COLUMN IF NOT EXISTS replaces_image_id UUID REFERENCES public.product_images(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS archived_at TIMESTAMPTZ;

-- -----------------------------------------------------------------------------
-- 5. New Domain Tables: seller_media, order_evidence, customer_disclosures
-- -----------------------------------------------------------------------------
CREATE TABLE public.seller_media (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  facility_id UUID,
  category public.seller_media_category NOT NULL,
  bucket_name TEXT NOT NULL DEFAULT 'seller-media' CHECK (bucket_name = 'seller-media'),
  storage_path TEXT NOT NULL,
  thumbnail_path TEXT,
  caption TEXT,
  mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp')),
  file_size_bytes BIGINT NOT NULL CHECK (file_size_bytes > 0 AND file_size_bytes <= 5242880),
  width_px INTEGER CHECK (width_px IS NULL OR width_px > 0),
  height_px INTEGER CHECK (height_px IS NULL OR height_px > 0),
  sha256_checksum TEXT,
  scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  review_status public.media_review_status NOT NULL DEFAULT 'pending',
  is_public_disclosable BOOLEAN NOT NULL DEFAULT FALSE,
  version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  replaces_media_id UUID REFERENCES public.seller_media(id) ON DELETE RESTRICT,
  uploaded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  rejection_reason TEXT,
  legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  legal_restriction_reason TEXT,
  legal_order_reference TEXT,
  legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  legal_restricted_at TIMESTAMPTZ,
  storage_object_erased_at TIMESTAMPTZ,
  archived_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (bucket_name, storage_path),
  FOREIGN KEY (facility_id, seller_id) REFERENCES public.seller_facilities(id, seller_id) ON DELETE RESTRICT,
  CONSTRAINT chk_seller_media_path_exact CHECK (
    storage_path ~ ('^' || seller_id::TEXT || '/' || category::TEXT || '/' || id::TEXT || '\.(jpg|jpeg|png|webp)$')
  )
);
CREATE INDEX idx_seller_media_seller_cat ON public.seller_media(seller_id, category);
CREATE INDEX idx_seller_media_facility ON public.seller_media(facility_id) WHERE facility_id IS NOT NULL;
ALTER TABLE public.seller_media ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.order_evidence (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  shipment_id UUID REFERENCES public.logistics_shipments(id) ON DELETE RESTRICT,
  assignment_id UUID REFERENCES public.delivery_assignments(id) ON DELETE RESTRICT,
  complaint_id UUID REFERENCES public.complaints(id) ON DELETE RESTRICT,
  stage public.order_evidence_stage NOT NULL,
  bucket_name TEXT NOT NULL DEFAULT 'order-evidence' CHECK (bucket_name = 'order-evidence'),
  storage_path TEXT NOT NULL,
  mime_type TEXT NOT NULL CHECK (mime_type IN ('image/jpeg', 'image/png', 'image/webp', 'application/pdf')),
  file_size_bytes BIGINT NOT NULL CHECK (file_size_bytes > 0 AND file_size_bytes <= 8388608),
  sha256_checksum TEXT,
  scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  notes TEXT,
  customer_visible BOOLEAN NOT NULL DEFAULT FALSE,
  uploaded_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  archived_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (bucket_name, storage_path),
  CONSTRAINT chk_order_evidence_path_exact CHECK (
    storage_path ~ ('^' || order_id::TEXT || '/' || stage::TEXT || '/' || id::TEXT || '\.(pdf|jpg|jpeg|png|webp)$')
  )
);
CREATE INDEX idx_order_evidence_order_stage ON public.order_evidence(order_id, stage);
CREATE INDEX idx_order_evidence_assignment ON public.order_evidence(assignment_id) WHERE assignment_id IS NOT NULL;
ALTER TABLE public.order_evidence ENABLE ROW LEVEL SECURITY;

CREATE TABLE public.customer_disclosures (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  source_table TEXT NOT NULL CHECK (source_table IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media')),
  source_id UUID NOT NULL,
  source_scope public.disclosure_source_scope NOT NULL,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  product_id UUID REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE RESTRICT,
  facility_id UUID,
  display_title TEXT NOT NULL,
  document_type TEXT NOT NULL,
  issuing_authority TEXT,
  safe_reference_number TEXT,
  scope_disclaimer TEXT NOT NULL,
  issue_date DATE,
  testing_date DATE,
  expiry_date DATE,
  disclosure_bucket TEXT NOT NULL DEFAULT 'verification-documents'
    CHECK (disclosure_bucket = 'verification-documents'),
  disclosure_path TEXT NOT NULL,
  mime_type TEXT NOT NULL CHECK (mime_type IN ('application/pdf', 'image/jpeg', 'image/png', 'image/webp')),
  file_size_bytes BIGINT NOT NULL CHECK (file_size_bytes > 0 AND file_size_bytes <= 15728640),
  sha256_checksum TEXT,
  scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  redaction_confirmed BOOLEAN NOT NULL DEFAULT FALSE,
  status public.disclosure_status NOT NULL DEFAULT 'pending_redaction',
  version INTEGER NOT NULL DEFAULT 1 CHECK (version > 0),
  replaces_disclosure_id UUID REFERENCES public.customer_disclosures(id) ON DELETE RESTRICT,
  approved_by UUID REFERENCES public.users(id) ON DELETE RESTRICT,
  approved_at TIMESTAMPTZ,
  published_at TIMESTAMPTZ,
  revoked_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  revoked_at TIMESTAMPTZ,
  revocation_reason TEXT,
  legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  legal_restriction_reason TEXT,
  legal_order_reference TEXT,
  legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  legal_restricted_at TIMESTAMPTZ,
  storage_object_erased_at TIMESTAMPTZ,
  archived_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (disclosure_bucket, disclosure_path),
  FOREIGN KEY (facility_id, seller_id) REFERENCES public.seller_facilities(id, seller_id) ON DELETE RESTRICT,
  CONSTRAINT chk_disclosure_path_exact CHECK (
    disclosure_path ~ ('^' || seller_id::TEXT || '/disclosures/' || id::TEXT || '\.(pdf|jpg|jpeg|png|webp)$')
  ),
  CONSTRAINT chk_disclosure_publish_gate CHECK (
    status <> 'published'
    OR (redaction_confirmed = TRUE AND scan_status = 'clean' AND approved_by IS NOT NULL AND legal_restriction_status = 'none')
  ),
  CONSTRAINT chk_disclosure_table_scope CHECK (
    (source_table = 'seller_documents' AND source_scope IN ('seller_premises_fssai', 'organic_cert_scope', 'other_verification')) OR
    (source_table = 'lab_reports' AND source_scope IN ('product_lab_report', 'batch_lab_report')) OR
    (source_table = 'quality_inspections' AND source_scope IN ('farm_inspection', 'facility_hygiene')) OR
    (source_table = 'seller_media' AND source_scope IN ('facility_hygiene', 'other_verification'))
  ),
  CONSTRAINT chk_fssai_scope_integrity CHECK (
    source_scope <> 'seller_premises_fssai' OR (product_id IS NULL AND batch_id IS NULL)
  )
);
CREATE INDEX idx_customer_disclosures_product ON public.customer_disclosures(product_id) WHERE status IN ('published', 'expired', 'historical');
CREATE INDEX idx_customer_disclosures_seller ON public.customer_disclosures(seller_id) WHERE status IN ('published', 'expired', 'historical');
CREATE INDEX idx_customer_disclosures_source ON public.customer_disclosures(source_table, source_id);
ALTER TABLE public.customer_disclosures ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 6. Six Canonical Active Storage Buckets + Safe Legacy 00010 Retirement
-- -----------------------------------------------------------------------------
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('product-media-staging',  'product-media-staging',  FALSE, 5242880,  ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('product-images',         'product-images',         TRUE,  3145728,  ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('seller-media',           'seller-media',           FALSE, 5242880,  ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('verification-documents', 'verification-documents', FALSE, 15728640, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('identity-documents',     'identity-documents',     FALSE, 10485760, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('order-evidence',         'order-evidence',         FALSE, 8388608,  ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO UPDATE SET
  public = EXCLUDED.public,
  file_size_limit = EXCLUDED.file_size_limit,
  allowed_mime_types = EXCLUDED.allowed_mime_types;

-- Keep legacy 00010 buckets private (NEVER delete non-empty buckets!)
UPDATE storage.buckets
   SET public = FALSE
 WHERE id IN ('seller-kyc-docs', 'lab-reports', 'inspection-evidence', 'proof-of-delivery');

-- Drop ALL conflicting permissive policies from 00007 & 00010
DROP POLICY IF EXISTS storage_kyc_owner_upload ON storage.objects;
DROP POLICY IF EXISTS storage_kyc_read ON storage.objects;
DROP POLICY IF EXISTS storage_lab_owner_upload ON storage.objects;
DROP POLICY IF EXISTS storage_lab_read ON storage.objects;
DROP POLICY IF EXISTS storage_inspection_write ON storage.objects;
DROP POLICY IF EXISTS storage_inspection_read ON storage.objects;
DROP POLICY IF EXISTS storage_pod_upload ON storage.objects;
DROP POLICY IF EXISTS storage_pod_read ON storage.objects;
DROP POLICY IF EXISTS storage_product_images_public_read ON storage.objects;
DROP POLICY IF EXISTS storage_product_images_owner_write ON storage.objects;
DROP POLICY IF EXISTS storage_product_images_owner_delete ON storage.objects;

DROP POLICY IF EXISTS seller_documents_own_or_admin ON public.seller_documents;
DROP POLICY IF EXISTS product_images_read ON public.product_images;
DROP POLICY IF EXISTS product_images_manage ON public.product_images;
DROP POLICY IF EXISTS inspections_admin_write ON public.quality_inspections;
DROP POLICY IF EXISTS lab_reports_admin_update ON public.lab_reports;

-- -----------------------------------------------------------------------------
-- 7. Helper Functions (SECURITY DEFINER, locked search_path)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.partner_assigned_to_order(p_order_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.logistics_shipments ls
    JOIN public.delivery_assignments da ON da.shipment_id = ls.id
    WHERE ls.order_id = p_order_id
      AND da.delivery_partner_id = public.current_delivery_partner_id()
      AND da.status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
  );
$$;

CREATE OR REPLACE FUNCTION public.partner_assigned_to_order_stage(p_order_id UUID, p_stage TEXT)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT auth.uid() IS NOT NULL AND EXISTS (
    SELECT 1
    FROM public.logistics_shipments ls
    JOIN public.delivery_assignments da ON da.shipment_id = ls.id
    WHERE ls.order_id = p_order_id
      AND da.delivery_partner_id = public.current_delivery_partner_id()
      AND da.status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
      AND (
        (da.assignment_type = 'last_mile' AND p_stage IN ('delivery_pod', 'damage')) OR
        (da.assignment_type IN ('pickup', 'hub_transfer') AND p_stage IN ('hub_receiving', 'damage'))
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.user_can_insert_order_evidence(
  p_order_id UUID, p_shipment_id UUID, p_assignment_id UUID,
  p_complaint_id UUID, p_stage public.order_evidence_stage
)
RETURNS BOOLEAN LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_ship_order UUID; v_assign_ship UUID; v_assign_partner UUID;
  v_assign_type public.delivery_assignment_type; v_assign_status TEXT; v_comp_order UUID;
BEGIN
  IF auth.uid() IS NULL THEN RETURN FALSE; END IF;

  IF p_shipment_id IS NOT NULL THEN
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = p_shipment_id;
    IF NOT FOUND OR v_ship_order <> p_order_id THEN RETURN FALSE; END IF;
  END IF;

  IF p_assignment_id IS NOT NULL THEN
    SELECT shipment_id, delivery_partner_id, assignment_type, status
      INTO v_assign_ship, v_assign_partner, v_assign_type, v_assign_status
      FROM public.delivery_assignments WHERE id = p_assignment_id;
    IF NOT FOUND THEN RETURN FALSE; END IF;
    IF p_shipment_id IS NOT NULL AND v_assign_ship <> p_shipment_id THEN RETURN FALSE; END IF;
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = v_assign_ship;
    IF v_ship_order <> p_order_id THEN RETURN FALSE; END IF;
  END IF;

  IF p_complaint_id IS NOT NULL THEN
    SELECT order_id INTO v_comp_order FROM public.complaints WHERE id = p_complaint_id;
    IF NOT FOUND OR (v_comp_order IS NOT NULL AND v_comp_order <> p_order_id) THEN RETURN FALSE; END IF;
  END IF;

  IF public.has_role('super_admin') OR public.has_role('admin')
     OR public.has_role('ops_manager') OR public.has_role('hub_manager') THEN RETURN TRUE; END IF;
  IF public.has_role('support_agent') AND p_stage IN ('complaint', 'return_refund', 'damage') THEN RETURN TRUE; END IF;
  IF public.seller_has_order(p_order_id) AND p_stage IN ('packing', 'dispatch', 'damage') THEN RETURN TRUE; END IF;
  IF public.customer_owns_order(p_order_id) AND p_stage IN ('complaint', 'return_refund', 'damage') THEN RETURN TRUE; END IF;
  IF v_assign_partner IS NOT NULL
     AND v_assign_partner = public.current_delivery_partner_id()
     AND v_assign_status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
     AND (
       (v_assign_type = 'last_mile' AND p_stage IN ('delivery_pod', 'damage')) OR
       (v_assign_type IN ('pickup', 'hub_transfer') AND p_stage IN ('hub_receiving', 'damage'))
     ) THEN RETURN TRUE; END IF;

  RETURN FALSE;
END;
$$;

-- Live revalidation of disclosure copy, source record, ownership & scope on every signed-URL request
CREATE OR REPLACE FUNCTION public.check_disclosure_deliverability(p_disclosure_id UUID)
RETURNS JSONB LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = public AS $$
DECLARE
  d public.customer_disclosures%ROWTYPE;
  v_doc public.seller_documents%ROWTYPE;
  v_lab public.lab_reports%ROWTYPE;
  v_insp public.quality_inspections%ROWTYPE;
  v_med public.seller_media%ROWTYPE;
  v_prod_seller UUID;
  v_batch_prod UUID;
  v_batch_seller UUID;
  v_fac_type TEXT;
  v_fac_active BOOLEAN;
  v_is_expired BOOLEAN := FALSE;
BEGIN
  SELECT * INTO d FROM public.customer_disclosures WHERE id = p_disclosure_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'disclosure_not_found');
  END IF;
  IF d.status NOT IN ('published', 'expired', 'historical')
     OR d.scan_status <> 'clean'
     OR d.redaction_confirmed <> TRUE
     OR d.legal_restriction_status <> 'none'
     OR d.storage_object_erased_at IS NOT NULL THEN
    RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'disclosure_ineligible');
  END IF;
  IF d.expiry_date IS NOT NULL AND d.expiry_date < CURRENT_DATE THEN
    v_is_expired := TRUE;
  END IF;

  -- Verify linked product/batch/facility ownership still matches declared seller
  IF d.product_id IS NOT NULL THEN
    SELECT seller_id INTO v_prod_seller FROM public.products WHERE id = d.product_id;
    IF NOT FOUND OR v_prod_seller <> d.seller_id THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'product_ownership_mismatch');
    END IF;
  END IF;
  IF d.batch_id IS NOT NULL THEN
    SELECT product_id, seller_id INTO v_batch_prod, v_batch_seller FROM public.product_batches WHERE id = d.batch_id;
    IF NOT FOUND OR v_batch_seller <> d.seller_id OR (d.product_id IS NOT NULL AND v_batch_prod <> d.product_id) THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'batch_ownership_mismatch');
    END IF;
  END IF;
  IF d.facility_id IS NOT NULL THEN
    SELECT facility_type, is_active INTO v_fac_type, v_fac_active
      FROM public.seller_facilities WHERE id = d.facility_id AND seller_id = d.seller_id;
    IF NOT FOUND OR v_fac_active <> TRUE THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'facility_ownership_or_status_invalid');
    END IF;
  END IF;

  IF d.source_table = 'seller_documents' THEN
    SELECT * INTO v_doc FROM public.seller_documents WHERE id = d.source_id;
    IF NOT FOUND OR v_doc.seller_id <> d.seller_id
       OR v_doc.document_scope IN ('identity', 'private_legal')
       OR (d.facility_id IS NOT NULL AND v_doc.facility_id IS DISTINCT FROM d.facility_id)
       OR (d.source_scope = 'seller_premises_fssai' AND (v_doc.document_type <> 'fssai_license' OR v_doc.facility_id IS NULL))
       OR (d.source_scope = 'organic_cert_scope' AND (v_doc.certification_scope IS NULL OR length(trim(v_doc.certification_scope)) = 0))
       OR v_doc.status NOT IN ('approved', 'expired')
       OR v_doc.scan_status <> 'clean'
       OR v_doc.legal_restriction_status <> 'none'
       OR v_doc.storage_object_erased_at IS NOT NULL THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'source_document_invalid');
    END IF;
    IF v_doc.status = 'expired' OR (v_doc.expires_at IS NOT NULL AND v_doc.expires_at < CURRENT_DATE) THEN
      v_is_expired := TRUE;
    END IF;
  ELSIF d.source_table = 'lab_reports' THEN
    SELECT * INTO v_lab FROM public.lab_reports WHERE id = d.source_id;
    IF NOT FOUND OR v_lab.seller_id <> d.seller_id
       OR v_lab.product_id IS DISTINCT FROM d.product_id
       OR (d.source_scope = 'batch_lab_report' AND v_lab.batch_id IS DISTINCT FROM d.batch_id)
       OR v_lab.status NOT IN ('approved', 'expired')
       OR v_lab.scan_status <> 'clean'
       OR v_lab.legal_restriction_status <> 'none'
       OR v_lab.storage_object_erased_at IS NOT NULL THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'source_lab_report_invalid');
    END IF;
    IF v_lab.status = 'expired' OR (v_lab.expires_at IS NOT NULL AND v_lab.expires_at < CURRENT_DATE) THEN
      v_is_expired := TRUE;
    END IF;
  ELSIF d.source_table = 'quality_inspections' THEN
    SELECT * INTO v_insp FROM public.quality_inspections WHERE id = d.source_id;
    IF NOT FOUND OR v_insp.seller_id <> d.seller_id
       OR v_insp.facility_id IS DISTINCT FROM d.facility_id
       OR (d.source_scope = 'farm_inspection' AND v_fac_type IS DISTINCT FROM 'farm')
       OR v_insp.result <> 'passed'
       OR v_insp.legal_restriction_status <> 'none'
       OR v_insp.storage_object_erased_at IS NOT NULL THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'source_inspection_invalid');
    END IF;
    IF v_insp.expires_at IS NOT NULL AND v_insp.expires_at <= NOW() THEN
      v_is_expired := TRUE;
    END IF;
  ELSIF d.source_table = 'seller_media' THEN
    SELECT * INTO v_med FROM public.seller_media WHERE id = d.source_id;
    IF NOT FOUND OR v_med.seller_id <> d.seller_id
       OR (d.facility_id IS NOT NULL AND v_med.facility_id IS DISTINCT FROM d.facility_id)
       OR v_med.review_status <> 'approved'
       OR v_med.scan_status <> 'clean'
       OR v_med.is_public_disclosable <> TRUE
       OR v_med.legal_restriction_status <> 'none'
       OR v_med.storage_object_erased_at IS NOT NULL THEN
      RETURN jsonb_build_object('deliverable', FALSE, 'reason', 'source_media_invalid');
    END IF;
  END IF;

  RETURN jsonb_build_object(
    'deliverable', TRUE,
    'bucket', d.disclosure_bucket,
    'path', d.disclosure_path,
    'display_status', CASE WHEN d.status = 'historical' THEN 'historical' WHEN v_is_expired THEN 'expired' ELSE 'published' END,
    'is_expired_or_historical', (v_is_expired OR d.status IN ('expired', 'historical'))
  );
END;
$$;

-- Safe public projection RPC — NEVER exposes disclosure_path, source_id, checksums,
-- reviewer UUIDs, revocation reasons, or legal restriction metadata!
CREATE OR REPLACE FUNCTION public.get_public_customer_disclosures(
  p_product_id UUID DEFAULT NULL,
  p_seller_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id UUID,
  source_scope public.disclosure_source_scope,
  seller_id UUID,
  product_id UUID,
  batch_id UUID,
  facility_id UUID,
  display_title TEXT,
  document_type TEXT,
  issuing_authority TEXT,
  safe_reference_number TEXT,
  scope_disclaimer TEXT,
  issue_date DATE,
  testing_date DATE,
  expiry_date DATE,
  display_status TEXT,
  version INTEGER,
  published_at TIMESTAMPTZ
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT
    d.id, d.source_scope, d.seller_id, d.product_id, d.batch_id, d.facility_id,
    d.display_title, d.document_type, d.issuing_authority, d.safe_reference_number,
    d.scope_disclaimer, d.issue_date, d.testing_date, d.expiry_date,
    (chk.res->>'display_status')::TEXT AS display_status,
    d.version, d.published_at
  FROM public.customer_disclosures d
  CROSS JOIN LATERAL (SELECT public.check_disclosure_deliverability(d.id) AS res) chk
  WHERE (chk.res->>'deliverable')::BOOLEAN = TRUE
    AND (p_product_id IS NULL OR d.product_id = p_product_id)
    AND (p_seller_id IS NULL OR d.seller_id = p_seller_id)
  ORDER BY d.published_at DESC NULLS LAST, d.created_at DESC;
$$;

-- -----------------------------------------------------------------------------
-- 8. Triggers: Order Evidence Integrity, Disclosure Validation, Auto-Revocation,
--    Column Guards & Hard-Delete Blockers
-- -----------------------------------------------------------------------------
-- Trigger-based canonical path validators (allows unrelated UPDATEs on legacy rows!)
CREATE OR REPLACE FUNCTION public.validate_seller_document_path()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT'
     OR NEW.storage_path IS DISTINCT FROM OLD.storage_path
     OR NEW.bucket_name IS DISTINCT FROM OLD.bucket_name
     OR NEW.document_scope IS DISTINCT FROM OLD.document_scope
     OR NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
    IF NEW.document_scope = 'identity' THEN
      IF NEW.bucket_name <> 'identity-documents'
         OR NEW.storage_path !~ ('^' || NEW.seller_id::TEXT || '/' || NEW.id::TEXT || '\.(pdf|jpg|jpeg|png|webp)$') THEN
        RAISE EXCEPTION 'Identity documents must use identity-documents/<seller_id>/<doc_id>.<ext>.';
      END IF;
    ELSE
      IF NEW.bucket_name <> 'verification-documents'
         OR NEW.storage_path !~ ('^' || NEW.seller_id::TEXT || '/originals/seller_docs/' || NEW.id::TEXT || '\.(pdf|jpg|jpeg|png|webp)$') THEN
        RAISE EXCEPTION 'Non-identity documents must use verification-documents/<seller_id>/originals/seller_docs/<doc_id>.<ext>.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_seller_documents_validate_path
  BEFORE INSERT OR UPDATE ON public.seller_documents
  FOR EACH ROW EXECUTE FUNCTION public.validate_seller_document_path();

CREATE OR REPLACE FUNCTION public.validate_lab_report_path()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_OP = 'INSERT'
     OR NEW.storage_path IS DISTINCT FROM OLD.storage_path
     OR NEW.bucket_name IS DISTINCT FROM OLD.bucket_name
     OR NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
    IF NEW.bucket_name <> 'verification-documents'
       OR NEW.storage_path !~ ('^' || NEW.seller_id::TEXT || '/originals/seller_docs/' || NEW.id::TEXT || '\.(pdf|jpg|jpeg|png|webp)$') THEN
      RAISE EXCEPTION 'Lab reports must use verification-documents/<seller_id>/originals/seller_docs/<report_id>.<ext>.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_lab_reports_validate_path
  BEFORE INSERT OR UPDATE ON public.lab_reports
  FOR EACH ROW EXECUTE FUNCTION public.validate_lab_report_path();

CREATE OR REPLACE FUNCTION public.validate_order_evidence_integrity()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_ship_order UUID; v_assign_ship UUID; v_comp_order UUID;
BEGIN
  IF NEW.shipment_id IS NOT NULL THEN
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = NEW.shipment_id;
    IF NOT FOUND OR v_ship_order <> NEW.order_id THEN RAISE EXCEPTION 'shipment_id does not belong to order_id.'; END IF;
  END IF;
  IF NEW.assignment_id IS NOT NULL THEN
    SELECT shipment_id INTO v_assign_ship FROM public.delivery_assignments WHERE id = NEW.assignment_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'assignment_id not found.'; END IF;
    IF NEW.shipment_id IS NOT NULL AND v_assign_ship <> NEW.shipment_id THEN RAISE EXCEPTION 'assignment_id does not belong to shipment_id.'; END IF;
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = v_assign_ship;
    IF v_ship_order <> NEW.order_id THEN RAISE EXCEPTION 'assignment_id does not belong to order_id.'; END IF;
  END IF;
  IF NEW.complaint_id IS NOT NULL THEN
    SELECT order_id INTO v_comp_order FROM public.complaints WHERE id = NEW.complaint_id;
    IF NOT FOUND OR (v_comp_order IS NOT NULL AND v_comp_order <> NEW.order_id) THEN RAISE EXCEPTION 'complaint_id does not match order_id.'; END IF;
  END IF;
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('ops_manager') OR public.has_role('hub_manager')
  ) THEN
    NEW.scan_status := 'pending';
    NEW.customer_visible := FALSE;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_order_evidence_validate BEFORE INSERT OR UPDATE ON public.order_evidence FOR EACH ROW EXECUTE FUNCTION public.validate_order_evidence_integrity();

CREATE OR REPLACE FUNCTION public.validate_customer_disclosure_source()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_doc public.seller_documents%ROWTYPE;
  v_lab public.lab_reports%ROWTYPE;
  v_insp public.quality_inspections%ROWTYPE;
  v_media public.seller_media%ROWTYPE;
  v_fac_type TEXT;
  v_fac_active BOOLEAN;
  v_prod_seller UUID;
  v_batch_prod UUID;
  v_batch_seller UUID;
BEGIN
  IF NEW.product_id IS NOT NULL THEN
    SELECT seller_id INTO v_prod_seller FROM public.products WHERE id = NEW.product_id;
    IF NOT FOUND OR v_prod_seller <> NEW.seller_id THEN RAISE EXCEPTION 'product_id does not belong to seller_id.'; END IF;
  END IF;
  IF NEW.batch_id IS NOT NULL THEN
    SELECT product_id, seller_id INTO v_batch_prod, v_batch_seller FROM public.product_batches WHERE id = NEW.batch_id;
    IF NOT FOUND OR v_batch_seller <> NEW.seller_id OR (NEW.product_id IS NOT NULL AND v_batch_prod <> NEW.product_id) THEN
      RAISE EXCEPTION 'batch_id does not belong to declared seller_id/product_id.';
    END IF;
  END IF;
  IF NEW.facility_id IS NOT NULL THEN
    SELECT facility_type, is_active INTO v_fac_type, v_fac_active
      FROM public.seller_facilities WHERE id = NEW.facility_id AND seller_id = NEW.seller_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'facility_id does not belong to seller_id.'; END IF;
    IF NEW.status = 'published' AND v_fac_active <> TRUE THEN RAISE EXCEPTION 'Cannot publish disclosure for an inactive facility.'; END IF;
  END IF;

  IF NEW.source_table = 'seller_documents' THEN
    SELECT * INTO v_doc FROM public.seller_documents WHERE id = NEW.source_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Source seller_document % not found.', NEW.source_id; END IF;
    IF v_doc.seller_id <> NEW.seller_id THEN RAISE EXCEPTION 'seller_id mismatch with source seller_document.'; END IF;
    IF v_doc.document_scope IN ('identity', 'private_legal') THEN RAISE EXCEPTION 'Identity/private legal documents may never be disclosed.'; END IF;
    IF NEW.facility_id IS NOT NULL AND v_doc.facility_id IS DISTINCT FROM NEW.facility_id THEN RAISE EXCEPTION 'facility_id mismatch with source seller_document.'; END IF;
    IF NEW.source_scope = 'seller_premises_fssai' THEN
      IF v_doc.document_type <> 'fssai_license' OR NEW.product_id IS NOT NULL OR NEW.batch_id IS NOT NULL THEN
        RAISE EXCEPTION 'FSSAI disclosure must reference fssai_license and be seller/premises-scoped.';
      END IF;
      IF v_doc.facility_id IS NULL THEN
        RAISE EXCEPTION 'FSSAI disclosure requires source seller_document linked to an owned seller_facilities row.';
      END IF;
    END IF;
    IF NEW.source_scope = 'organic_cert_scope' AND (v_doc.certification_scope IS NULL OR length(trim(v_doc.certification_scope)) = 0) THEN
      RAISE EXCEPTION 'Organic disclosure requires certification_scope on source document.';
    END IF;
    IF NEW.status = 'published' AND (v_doc.status <> 'approved' OR v_doc.scan_status <> 'clean' OR v_doc.legal_restriction_status <> 'none') THEN
      RAISE EXCEPTION 'Source seller_document is not approved, clean, and unrestricted.';
    END IF;
  ELSIF NEW.source_table = 'lab_reports' THEN
    SELECT * INTO v_lab FROM public.lab_reports WHERE id = NEW.source_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Source lab_report % not found.', NEW.source_id; END IF;
    IF v_lab.seller_id <> NEW.seller_id THEN RAISE EXCEPTION 'seller_id mismatch with source lab_report.'; END IF;
    IF NEW.source_scope = 'product_lab_report' AND (NEW.product_id IS NULL OR v_lab.product_id IS DISTINCT FROM NEW.product_id) THEN
      RAISE EXCEPTION 'product_lab_report must match source lab_report.product_id.';
    END IF;
    IF NEW.source_scope = 'batch_lab_report' AND (NEW.batch_id IS NULL OR v_lab.batch_id IS DISTINCT FROM NEW.batch_id OR v_lab.product_id IS DISTINCT FROM NEW.product_id) THEN
      RAISE EXCEPTION 'batch_lab_report must match source product_id and batch_id.';
    END IF;
    IF NEW.status = 'published' AND (v_lab.status <> 'approved' OR v_lab.scan_status <> 'clean' OR v_lab.legal_restriction_status <> 'none') THEN
      RAISE EXCEPTION 'Source lab_report is not approved, clean, and unrestricted.';
    END IF;
  ELSIF NEW.source_table = 'quality_inspections' THEN
    SELECT * INTO v_insp FROM public.quality_inspections WHERE id = NEW.source_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Source quality_inspection % not found.', NEW.source_id; END IF;
    IF v_insp.seller_id <> NEW.seller_id THEN RAISE EXCEPTION 'seller_id mismatch with source quality_inspection.'; END IF;
    IF NEW.facility_id IS NULL OR v_insp.facility_id IS DISTINCT FROM NEW.facility_id THEN
      RAISE EXCEPTION 'Inspection disclosure must match source quality_inspection.facility_id.';
    END IF;
    IF NEW.source_scope = 'farm_inspection' THEN
      SELECT facility_type INTO v_fac_type FROM public.seller_facilities WHERE id = NEW.facility_id AND seller_id = NEW.seller_id;
      IF NOT FOUND OR v_fac_type <> 'farm' THEN RAISE EXCEPTION 'farm_inspection requires an owned farm facility.'; END IF;
    END IF;
    IF NEW.status = 'published' AND (v_insp.result <> 'passed' OR v_insp.legal_restriction_status <> 'none') THEN
      RAISE EXCEPTION 'Source quality_inspection has not passed or is legally restricted.';
    END IF;
  ELSIF NEW.source_table = 'seller_media' THEN
    SELECT * INTO v_media FROM public.seller_media WHERE id = NEW.source_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Source seller_media % not found.', NEW.source_id; END IF;
    IF v_media.seller_id <> NEW.seller_id THEN RAISE EXCEPTION 'seller_id mismatch with source seller_media.'; END IF;
    IF NEW.facility_id IS NOT NULL AND v_media.facility_id IS DISTINCT FROM NEW.facility_id THEN RAISE EXCEPTION 'facility_id mismatch.'; END IF;
    IF NEW.status = 'published' AND (v_media.review_status <> 'approved' OR v_media.scan_status <> 'clean' OR v_media.is_public_disclosable = FALSE OR v_media.legal_restriction_status <> 'none') THEN
      RAISE EXCEPTION 'Source seller_media is not approved, clean, disclosable, and unrestricted.';
    END IF;
  END IF;
  IF NEW.status = 'published' AND NEW.expiry_date IS NOT NULL AND NEW.expiry_date < CURRENT_DATE THEN
    RAISE EXCEPTION 'Cannot publish an expired disclosure as currently valid.';
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_customer_disclosures_validate BEFORE INSERT OR UPDATE ON public.customer_disclosures FOR EACH ROW EXECUTE FUNCTION public.validate_customer_disclosure_source();

CREATE OR REPLACE FUNCTION public.auto_sync_disclosure_on_source_change()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_invalid BOOLEAN := FALSE; v_reason TEXT; v_target public.disclosure_status := 'revoked';
BEGIN
  IF TG_TABLE_NAME = 'seller_documents' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.facility_id IS DISTINCT FROM OLD.facility_id
       OR NEW.document_type IS DISTINCT FROM OLD.document_type
       OR NEW.document_scope IS DISTINCT FROM OLD.document_scope
       OR NEW.certification_scope IS DISTINCT FROM OLD.certification_scope
       OR NEW.status IN ('rejected', 'revoked')
       OR NEW.scan_status <> 'clean'
       OR NEW.legal_restriction_status <> 'none' THEN
      v_invalid := TRUE; v_reason := 'Source document status, ownership, scope, scan, or legal status changed.';
    ELSIF NEW.status = 'expired' OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE) THEN
      v_invalid := TRUE; v_target := 'expired'; v_reason := 'Source expired.';
    END IF;
  ELSIF TG_TABLE_NAME = 'lab_reports' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.product_id IS DISTINCT FROM OLD.product_id
       OR NEW.batch_id IS DISTINCT FROM OLD.batch_id
       OR NEW.status IN ('rejected', 'revoked')
       OR NEW.scan_status <> 'clean'
       OR NEW.legal_restriction_status <> 'none' THEN
      v_invalid := TRUE; v_reason := 'Source lab report status, ownership, scope, scan, or legal status changed.';
    ELSIF NEW.status = 'expired' OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE) THEN
      v_invalid := TRUE; v_target := 'expired'; v_reason := 'Source expired.';
    END IF;
  ELSIF TG_TABLE_NAME = 'quality_inspections' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.facility_id IS DISTINCT FROM OLD.facility_id
       OR NEW.result = 'failed'
       OR NEW.legal_restriction_status <> 'none' THEN
      v_invalid := TRUE; v_reason := 'Source inspection ownership, facility, result, or legal status changed.';
    END IF;
  ELSIF TG_TABLE_NAME = 'seller_media' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.facility_id IS DISTINCT FROM OLD.facility_id
       OR NEW.review_status IN ('rejected', 'revoked')
       OR NEW.scan_status <> 'clean'
       OR NEW.is_public_disclosable = FALSE
       OR NEW.legal_restriction_status <> 'none' THEN
      v_invalid := TRUE; v_reason := 'Source seller_media ownership, facility, disclosability, scan, or legal status changed.';
    END IF;
  END IF;
  IF v_invalid THEN
    UPDATE public.customer_disclosures
       SET status = v_target,
           revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, v_reason)
     WHERE source_table = TG_TABLE_NAME AND source_id = NEW.id AND status IN ('approved', 'published');
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_seller_docs_sync_disc AFTER UPDATE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_source_change();
CREATE TRIGGER trg_lab_reports_sync_disc AFTER UPDATE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_source_change();
CREATE TRIGGER trg_inspections_sync_disc AFTER UPDATE ON public.quality_inspections FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_source_change();
CREATE TRIGGER trg_seller_media_sync_disc AFTER UPDATE ON public.seller_media FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_source_change();

CREATE OR REPLACE FUNCTION public.auto_sync_disclosure_on_entity_change()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF TG_TABLE_NAME = 'products' AND NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked product ownership changed.')
     WHERE product_id = NEW.id AND status IN ('approved', 'published');
  ELSIF TG_TABLE_NAME = 'product_batches'
        AND (NEW.seller_id IS DISTINCT FROM OLD.seller_id OR NEW.product_id IS DISTINCT FROM OLD.product_id) THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked batch ownership or product changed.')
     WHERE batch_id = NEW.id AND status IN ('approved', 'published');
  ELSIF TG_TABLE_NAME = 'seller_facilities'
        AND (NEW.seller_id IS DISTINCT FROM OLD.seller_id
             OR NEW.facility_type IS DISTINCT FROM OLD.facility_type
             OR NEW.is_active IS DISTINCT FROM OLD.is_active) THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked facility ownership, type, or active status changed.')
     WHERE facility_id = NEW.id AND status IN ('approved', 'published');
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_products_sync_disc AFTER UPDATE ON public.products FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_entity_change();
CREATE TRIGGER trg_batches_sync_disc AFTER UPDATE ON public.product_batches FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_entity_change();
CREATE TRIGGER trg_facilities_sync_disc AFTER UPDATE ON public.seller_facilities FOR EACH ROW EXECUTE FUNCTION public.auto_sync_disclosure_on_entity_change();

CREATE OR REPLACE FUNCTION public.guard_seller_document_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending'; NEW.scan_status := 'pending'; NEW.legal_restriction_status := 'none';
      NEW.reviewed_by := NULL; NEW.reviewed_at := NULL; NEW.rejection_reason := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      RAISE EXCEPTION 'Only authorised compliance/admin reviewers may update seller_documents.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- Drop duplicate 00009 trigger before attaching the upgraded single guard trigger
DROP TRIGGER IF EXISTS trg_seller_documents_guard_privileged ON public.seller_documents;
DROP TRIGGER IF EXISTS trg_seller_documents_guard ON public.seller_documents;
CREATE TRIGGER trg_seller_documents_guard BEFORE INSERT OR UPDATE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.guard_seller_document_columns();

CREATE OR REPLACE FUNCTION public.guard_seller_media_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'; NEW.review_status := 'pending'; NEW.is_public_disclosable := FALSE;
      NEW.legal_restriction_status := 'none'; NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status OR NEW.review_status IS DISTINCT FROM OLD.review_status
         OR NEW.is_public_disclosable IS DISTINCT FROM OLD.is_public_disclosable
         OR NEW.storage_path IS DISTINCT FROM OLD.storage_path OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum
         OR NEW.legal_restriction_status IS DISTINCT FROM OLD.legal_restriction_status THEN
        RAISE EXCEPTION 'Only authorised PLAZ reviewers may modify scan, review, disclosure, integrity, or legal fields.';
      END IF;
      IF OLD.review_status = 'approved' THEN
        RAISE EXCEPTION 'Approved seller_media cannot be overwritten; insert a new version with replaces_media_id.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_seller_media_guard BEFORE INSERT OR UPDATE ON public.seller_media FOR EACH ROW EXECUTE FUNCTION public.guard_seller_media_columns();

CREATE OR REPLACE FUNCTION public.guard_product_image_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'; NEW.review_status := 'pending';
      NEW.published_bucket := NULL; NEW.published_path := NULL; NEW.thumbnail_path := NULL;
      NEW.published_at := NULL; NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status OR NEW.review_status IS DISTINCT FROM OLD.review_status
         OR NEW.published_bucket IS DISTINCT FROM OLD.published_bucket OR NEW.published_path IS DISTINCT FROM OLD.published_path
         OR NEW.thumbnail_path IS DISTINCT FROM OLD.thumbnail_path OR NEW.published_at IS DISTINCT FROM OLD.published_at THEN
        RAISE EXCEPTION 'Product image approval and promotion are restricted to authorised PLAZ reviewers/server.';
      END IF;
      IF OLD.review_status = 'approved' AND NEW.staging_path IS DISTINCT FROM OLD.staging_path THEN
        RAISE EXCEPTION 'Approved product images cannot be overwritten; insert a new version with replaces_image_id.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_product_images_guard BEFORE INSERT OR UPDATE ON public.product_images FOR EACH ROW EXECUTE FUNCTION public.guard_product_image_columns();

CREATE OR REPLACE FUNCTION public.guard_lab_report_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending'; NEW.scan_status := 'pending'; NEW.legal_restriction_status := 'none';
      NEW.reviewed_by := NULL; NEW.reviewed_at := NULL;
    ELSE
      RAISE EXCEPTION 'Only authorised PLAZ reviewers may update lab_reports.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
CREATE TRIGGER trg_lab_reports_guard BEFORE INSERT OR UPDATE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.guard_lab_report_columns();

-- -----------------------------------------------------------------------------
-- 9. Legal Restrict, Restore & Complete Erasure (Safeguard #3: originals,
--    thumbnails & EVERY linked disclosure copy queued for Storage erasure!)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.legal_restrict_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT, p_order_ref TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_rows INTEGER := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restrict evidence.';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented legal/privacy reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media', 'customer_disclosures') THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''restricted'', legal_restriction_reason = $1, legal_order_reference = $2, legal_restricted_by = auth.uid(), legal_restricted_at = NOW() WHERE id = $3 AND legal_restriction_status <> ''erased_legal_order''',
    p_table
  ) USING trim(p_reason), p_order_ref, p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restricted', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  IF p_table <> 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', legal_restriction_status = 'restricted',
           revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Source legally restricted: ' || trim(p_reason)
     WHERE source_table = p_table AND source_id = p_id AND legal_restriction_status <> 'erased_legal_order';
  ELSE
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Legally restricted: ' || trim(p_reason)
     WHERE id = p_id;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_RESTRICTION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'restricted', 'reason', trim(p_reason), 'order_ref', p_order_ref));
  RETURN jsonb_build_object('found', TRUE, 'restricted', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.legal_restore_evidence(p_table TEXT, p_id UUID, p_reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_rows INTEGER := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restore restricted evidence.';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented restoration reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media') THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;
  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''none'', legal_restriction_reason = $1, legal_restricted_by = auth.uid(), legal_restricted_at = NOW() WHERE id = $2 AND legal_restriction_status = ''restricted''',
    p_table
  ) USING trim(p_reason), p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restored', FALSE, 'note', 'Not found or irreversibly erased.');
  END IF;
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_RESTORATION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'none', 'reason', trim(p_reason), 'disclosures_auto_republished', FALSE));
  RETURN jsonb_build_object('found', TRUE, 'restored', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.legal_erase_evidence_pii(
  p_table TEXT, p_id UUID, p_order_ref TEXT, p_reason TEXT
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_rows INTEGER := 0; v_bucket TEXT; v_path TEXT; v_thumb TEXT; v_paths TEXT[] := '{}';
  v_disc RECORD; v_queued INTEGER := 0; v_extra TEXT;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may execute legal erasure.';
  END IF;
  IF length(trim(COALESCE(p_order_ref, ''))) < 4 OR length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Formal legal order reference and reason are mandatory.';
  END IF;

  IF p_table = 'seller_documents' THEN
    UPDATE public.seller_documents
       SET document_number = NULL, premises_label = NULL, legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'lab_reports' THEN
    UPDATE public.lab_reports
       SET sample_id_label = NULL, review_notes = NULL, tested_parameters = '{}'::jsonb,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'quality_inspections' THEN
    SELECT evidence_paths INTO v_paths FROM public.quality_inspections WHERE id = p_id;
    UPDATE public.quality_inspections
       SET inspection_notes = NULL, checklist_json = '{}'::jsonb, evidence_paths = '{}',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW()
     WHERE id = p_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'seller_media' THEN
    UPDATE public.seller_media
       SET caption = NULL, is_public_disclosable = FALSE, legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path, thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', display_title = 'Removed under legal order',
           issuing_authority = NULL, safe_reference_number = NULL,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(),
           revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Legal erasure order: ' || trim(p_order_ref),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING disclosure_bucket, disclosure_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'db_pii_erased', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  -- Queue original object (deduplicated)
  IF v_bucket IS NOT NULL AND v_path IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.background_jobs
       WHERE job_type = 'storage_legal_erase'
         AND payload_json->>'bucket' = v_bucket
         AND payload_json->>'path' = v_path
         AND status IN ('queued', 'running', 'succeeded')
     ) THEN
    INSERT INTO public.background_jobs (job_type, payload_json)
    VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_path, 'order_ref', trim(p_order_ref)));
    v_queued := v_queued + 1;
  END IF;

  -- Queue thumbnail object if present (deduplicated)
  IF v_bucket IS NOT NULL AND v_thumb IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.background_jobs
       WHERE job_type = 'storage_legal_erase'
         AND payload_json->>'bucket' = v_bucket
         AND payload_json->>'path' = v_thumb
         AND status IN ('queued', 'running', 'succeeded')
     ) THEN
    INSERT INTO public.background_jobs (job_type, payload_json)
    VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_thumb, 'order_ref', trim(p_order_ref)));
    v_queued := v_queued + 1;
  END IF;

  -- Queue inspection evidence_paths objects if present (deduplicated)
  IF array_length(v_paths, 1) IS NOT NULL THEN
    FOREACH v_extra IN ARRAY v_paths LOOP
      IF v_extra IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.background_jobs
        WHERE job_type = 'storage_legal_erase'
          AND payload_json->>'bucket' = 'verification-documents'
          AND payload_json->>'path' = v_extra
          AND status IN ('queued', 'running', 'succeeded')
      ) THEN
        INSERT INTO public.background_jobs (job_type, payload_json)
        VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', 'verification-documents', 'path', v_extra, 'order_ref', trim(p_order_ref)));
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  -- Revoke & queue EVERY linked customer disclosure copy (skip when p_table='customer_disclosures')
  IF p_table <> 'customer_disclosures' THEN
    FOR v_disc IN
      SELECT id, disclosure_bucket, disclosure_path FROM public.customer_disclosures
       WHERE source_table = p_table AND source_id = p_id
    LOOP
      UPDATE public.customer_disclosures
         SET status = 'revoked', display_title = 'Removed under legal order',
             issuing_authority = NULL, safe_reference_number = NULL,
             legal_restriction_status = 'erased_legal_order',
             legal_order_reference = trim(p_order_ref), revoked_by = auth.uid(), revoked_at = NOW(),
             revocation_reason = 'Legal erasure order: ' || trim(p_order_ref)
       WHERE id = v_disc.id;

      IF NOT EXISTS (
        SELECT 1 FROM public.background_jobs
        WHERE job_type = 'storage_legal_erase'
          AND payload_json->>'bucket' = v_disc.disclosure_bucket
          AND payload_json->>'path' = v_disc.disclosure_path
          AND status IN ('queued', 'running', 'succeeded')
      ) THEN
        INSERT INTO public.background_jobs (job_type, payload_json)
        VALUES ('storage_legal_erase', jsonb_build_object('table', 'customer_disclosures', 'id', v_disc.id, 'bucket', v_disc.disclosure_bucket, 'path', v_disc.disclosure_path, 'order_ref', trim(p_order_ref)));
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_ERASURE_DB_COMPLETE_STORAGE_QUEUED', p_table, p_id::TEXT,
    jsonb_build_object('order_ref', trim(p_order_ref), 'reason', trim(p_reason), 'storage_jobs_queued', v_queued,
      'backups_note', 'Encrypted backups roll off per retention schedule; non-PII audit record preserved.'));

  RETURN jsonb_build_object('found', TRUE, 'db_pii_erased', TRUE, 'storage_jobs_queued', v_queued);
END;
$$;

-- Hard-delete blocker on all 6 evidence tables
CREATE OR REPLACE FUNCTION public.prevent_evidence_hard_delete()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
BEGIN
  RAISE EXCEPTION 'Records in % cannot be hard-deleted. Use soft-archive (archived_at) or legal_restrict_evidence()/legal_erase_evidence_pii().', TG_TABLE_NAME;
END;
$$;
CREATE TRIGGER trg_seller_documents_no_delete BEFORE DELETE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();
CREATE TRIGGER trg_lab_reports_no_delete BEFORE DELETE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();
CREATE TRIGGER trg_quality_inspections_no_delete BEFORE DELETE ON public.quality_inspections FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();
CREATE TRIGGER trg_seller_media_no_delete BEFORE DELETE ON public.seller_media FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();
CREATE TRIGGER trg_customer_disclosures_no_delete BEFORE DELETE ON public.customer_disclosures FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();
CREATE TRIGGER trg_order_evidence_no_delete BEFORE DELETE ON public.order_evidence FOR EACH ROW EXECUTE FUNCTION public.prevent_evidence_hard_delete();

-- -----------------------------------------------------------------------------
-- 10. Executable Storage & Table RLS Policies (Safeguard #6: Complete SQL)
-- -----------------------------------------------------------------------------

-- Legacy inventory table (explicit compliance/ops/finance read only; no client deletes/writes)
CREATE POLICY legacy_inventory_admin_read ON public.legacy_storage_inventory
  FOR SELECT USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('ops_manager') OR public.has_role('finance_manager')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );

-- Strict read-only legacy preservation policies (ONLY objects snapshotted in legacy_storage_inventory; ZERO uploads!)
CREATE POLICY storage_legacy_kyc_readonly ON storage.objects
  FOR SELECT USING (
    bucket_id = 'seller-kyc-docs'
    AND EXISTS (
      SELECT 1 FROM public.legacy_storage_inventory l
      WHERE l.bucket_id = 'seller-kyc-docs' AND l.object_name = name
        AND (l.owner_seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'))
    )
  );
CREATE POLICY storage_legacy_lab_readonly ON storage.objects
  FOR SELECT USING (
    bucket_id IN ('lab-reports', 'inspection-evidence')
    AND EXISTS (
      SELECT 1 FROM public.legacy_storage_inventory l
      WHERE l.bucket_id = storage.objects.bucket_id AND l.object_name = name
        AND (l.owner_seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer'))
    )
  );
CREATE POLICY storage_legacy_pod_readonly ON storage.objects
  FOR SELECT USING (
    bucket_id = 'proof-of-delivery'
    AND EXISTS (
      SELECT 1 FROM public.legacy_storage_inventory l
      WHERE l.bucket_id = 'proof-of-delivery' AND l.object_name = name
        AND (
          l.owner_partner_id = public.current_delivery_partner_id()
          OR public.has_role('super_admin') OR public.has_role('admin')
          OR public.has_role('ops_manager') OR public.has_role('hub_manager')
          OR public.has_role('support_agent')
        )
    )
  );

-- 1. product-images (Public READ only — ZERO client INSERT/UPDATE/DELETE)
CREATE POLICY storage_product_images_public_read ON storage.objects
  FOR SELECT USING (bucket_id = 'product-images');

-- 2. product-media-staging (private; seller upload/read strictly under <seller_id>/)
CREATE POLICY storage_prod_staging_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-media-staging'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_prod_staging_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'product-media-staging'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
    )
  );

-- 3. seller-media (private; seller upload/read; admin read)
CREATE POLICY storage_seller_media_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-media'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_seller_media_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'seller-media'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
      OR public.has_role('ops_manager')
    )
  );

-- 4. verification-documents (/originals/seller_docs/ vs /originals/inspections/; ZERO client policy on /disclosures/)
CREATE POLICY storage_verif_seller_docs_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (storage.foldername(name))[3] = 'seller_docs'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_verif_inspections_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (storage.foldername(name))[3] = 'inspections'
    AND (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  );
CREATE POLICY storage_verif_originals_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
    )
  );

-- 5. identity-documents (NO quality_inspector / reviewer / ops / support / hub_manager)
CREATE POLICY storage_identity_owner_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'identity-documents'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_identity_restricted_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'identity-documents'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')
    )
  );

-- 6. order-evidence (path: <order_id>/<stage>/<uuid>.<ext>; stages & visibility enforced!)
CREATE POLICY storage_order_evidence_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'order-evidence'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(packing|dispatch|hub_receiving|delivery_pod|damage|complaint|return_refund)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (
      public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('ops_manager') OR public.has_role('hub_manager')
      OR (public.has_role('support_agent') AND (storage.foldername(name))[2] IN ('complaint', 'return_refund', 'damage'))
      OR (public.seller_has_order(((storage.foldername(name))[1])::UUID) AND (storage.foldername(name))[2] IN ('packing', 'dispatch', 'damage'))
      OR (public.customer_owns_order(((storage.foldername(name))[1])::UUID) AND (storage.foldername(name))[2] IN ('complaint', 'return_refund', 'damage'))
      OR public.partner_assigned_to_order_stage(((storage.foldername(name))[1])::UUID, (storage.foldername(name))[2])
    )
  );
CREATE POLICY storage_order_evidence_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'order-evidence'
    AND (
      public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('ops_manager') OR public.has_role('hub_manager')
      OR public.has_role('support_agent') OR public.has_role('finance_manager')
      OR public.has_role('quality_inspector')
      OR EXISTS (
        SELECT 1 FROM public.order_evidence oe
        WHERE oe.bucket_name = 'order-evidence'
          AND oe.storage_path = name
          AND oe.scan_status = 'clean'
          AND (
            public.seller_has_order(oe.order_id)
            OR (oe.customer_visible = TRUE AND public.customer_owns_order(oe.order_id))
            OR (oe.assignment_id IS NOT NULL AND EXISTS (
              SELECT 1 FROM public.delivery_assignments da
              WHERE da.id = oe.assignment_id AND da.delivery_partner_id = public.current_delivery_partner_id()
            ))
          )
      )
    )
  );

-- Table policies
CREATE POLICY seller_documents_select ON public.seller_documents
  FOR SELECT USING (
    (document_scope = 'identity' AND (
      seller_id = public.current_seller_id()
      OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')
    ))
    OR (document_scope <> 'identity' AND (
      seller_id = public.current_seller_id()
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
      OR public.has_role('ops_manager')
    ))
  );
CREATE POLICY seller_documents_insert ON public.seller_documents
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin'));
CREATE POLICY seller_documents_admin_update ON public.seller_documents
  FOR UPDATE USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR (document_scope <> 'identity' AND (public.has_role('quality_inspector') OR public.has_role('verification_reviewer')))
  )
  WITH CHECK (
    public.has_role('super_admin') OR public.has_role('admin')
    OR (document_scope <> 'identity' AND (public.has_role('quality_inspector') OR public.has_role('verification_reviewer')))
  );

CREATE POLICY product_images_read ON public.product_images
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id
        AND (
          (p.is_active = TRUE AND p.approval_status = 'approved'
            AND review_status = 'approved' AND scan_status = 'clean' AND published_path IS NOT NULL)
          OR p.seller_id = public.current_seller_id()
          OR public.has_role('super_admin') OR public.has_role('admin')
          OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
          OR public.has_role('ops_manager')
        )
    )
  );
CREATE POLICY product_images_seller_insert ON public.product_images
  FOR INSERT WITH CHECK (
    public.has_role('super_admin') OR public.has_role('admin')
    OR EXISTS (SELECT 1 FROM public.products p WHERE p.id = product_id AND p.seller_id = public.current_seller_id())
  );
CREATE POLICY product_images_update ON public.product_images
  FOR UPDATE USING (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer')
    OR EXISTS (SELECT 1 FROM public.products p WHERE p.id = product_id AND p.seller_id = public.current_seller_id())
  )
  WITH CHECK (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer')
    OR EXISTS (SELECT 1 FROM public.products p WHERE p.id = product_id AND p.seller_id = public.current_seller_id())
  );

CREATE POLICY inspections_insert ON public.quality_inspections
  FOR INSERT WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));
CREATE POLICY inspections_update ON public.quality_inspections
  FOR UPDATE USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

CREATE POLICY lab_reports_admin_update ON public.lab_reports
  FOR UPDATE USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer'));

CREATE POLICY seller_facilities_read ON public.seller_facilities
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
    OR public.has_role('ops_manager') OR public.has_role('hub_manager')
  );
CREATE POLICY seller_facilities_manage ON public.seller_facilities
  FOR ALL USING (seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin'));

CREATE POLICY seller_media_select ON public.seller_media
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
    OR public.has_role('ops_manager')
  );
CREATE POLICY seller_media_insert ON public.seller_media
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.has_role('super_admin') OR public.has_role('admin'));
CREATE POLICY seller_media_update ON public.seller_media
  FOR UPDATE USING (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  )
  WITH CHECK (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );

CREATE POLICY order_evidence_select ON public.order_evidence
  FOR SELECT USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('ops_manager') OR public.has_role('hub_manager')
    OR public.has_role('support_agent') OR public.has_role('finance_manager')
    OR public.has_role('quality_inspector')
    OR public.seller_has_order(order_id)
    OR (customer_visible = TRUE AND public.customer_owns_order(order_id))
    OR (assignment_id IS NOT NULL AND EXISTS (
      SELECT 1 FROM public.delivery_assignments da
      WHERE da.id = assignment_id AND da.delivery_partner_id = public.current_delivery_partner_id()
    ))
    OR uploaded_by = auth.uid()
  );
CREATE POLICY order_evidence_insert ON public.order_evidence
  FOR INSERT WITH CHECK (
    uploaded_by = auth.uid()
    AND public.user_can_insert_order_evidence(order_id, shipment_id, assignment_id, complaint_id, stage)
  );

-- Raw customer_disclosures table locked to owning seller + authorized staff.
-- Public/customer callers MUST use public.get_public_customer_disclosures() RPC!
CREATE POLICY customer_disclosures_staff_and_owner_read ON public.customer_disclosures
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('verification_reviewer') OR public.has_role('quality_inspector')
    OR public.has_role('support_agent')
  );
CREATE POLICY customer_disclosures_admin_write ON public.customer_disclosures
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer'));

-- -----------------------------------------------------------------------------
-- 11. Triggers & Execute Privileges
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.validate_seller_document_path() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_lab_report_path() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_order_evidence_integrity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_customer_disclosure_source() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.auto_sync_disclosure_on_source_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.auto_sync_disclosure_on_entity_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_document_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_media_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_lab_report_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_image_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prevent_evidence_hard_delete() FROM PUBLIC, anon, authenticated;

-- check_disclosure_deliverability returns internal bucket/path -> service_role ONLY!
REVOKE ALL ON FUNCTION public.check_disclosure_deliverability(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.check_disclosure_deliverability(UUID) TO service_role;

-- Safe public disclosure listing RPC (no internal paths, source IDs, or legal notes)
REVOKE ALL ON FUNCTION public.get_public_customer_disclosures(UUID, UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_public_customer_disclosures(UUID, UUID) TO anon, authenticated, service_role;

REVOKE ALL ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.legal_erase_evidence_pii(TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_erase_evidence_pii(TEXT, UUID, TEXT, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.partner_assigned_to_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.partner_assigned_to_order(UUID) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.partner_assigned_to_order_stage(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.partner_assigned_to_order_stage(UUID, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.user_can_insert_order_evidence(UUID, UUID, UUID, UUID, public.order_evidence_stage) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.user_can_insert_order_evidence(UUID, UUID, UUID, UUID, public.order_evidence_stage) TO authenticated, service_role;

CREATE TRIGGER trg_seller_facilities_updated_at BEFORE UPDATE ON public.seller_facilities FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_seller_media_updated_at BEFORE UPDATE ON public.seller_media FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_customer_disclosures_updated_at BEFORE UPDATE ON public.customer_disclosures FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
CREATE TRIGGER trg_customer_disclosures_audit AFTER INSERT OR UPDATE OR DELETE ON public.customer_disclosures FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();
CREATE TRIGGER trg_seller_documents_audit AFTER INSERT OR UPDATE OR DELETE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();
CREATE TRIGGER trg_lab_reports_audit AFTER INSERT OR UPDATE OR DELETE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();

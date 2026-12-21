-- =============================================================================
-- PLAZ Migration 00003: Catalog, Inventory, Batches & Quality Verification
-- Tables: product_categories, products, product_images, inventory,
--         product_batches, quality_inspections, lab_reports,
--         verification_badges, awarded_verification_badges
-- =============================================================================

CREATE TABLE public.product_categories (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  parent_id UUID REFERENCES public.product_categories(id) ON DELETE SET NULL,
  name TEXT NOT NULL,
  slug TEXT NOT NULL UNIQUE,
  description TEXT,
  image_url TEXT,
  requires_cold_chain BOOLEAN NOT NULL DEFAULT FALSE,
  requires_fssai BOOLEAN NOT NULL DEFAULT TRUE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_product_categories_parent ON public.product_categories(parent_id);

CREATE TABLE public.products (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  category_id UUID NOT NULL REFERENCES public.product_categories(id) ON DELETE RESTRICT,
  sku TEXT NOT NULL,
  name TEXT NOT NULL,
  slug TEXT NOT NULL,
  short_description TEXT,
  description TEXT,
  unit_label TEXT NOT NULL DEFAULT 'pack', -- e.g. '500g', '1L', 'kg', 'box'
  net_weight_kg NUMERIC(10, 3) NOT NULL CHECK (net_weight_kg > 0),
  length_cm NUMERIC(8, 2) CHECK (length_cm IS NULL OR length_cm > 0),
  width_cm NUMERIC(8, 2) CHECK (width_cm IS NULL OR width_cm > 0),
  height_cm NUMERIC(8, 2) CHECK (height_cm IS NULL OR height_cm > 0),
  base_price_inr NUMERIC(12, 2) NOT NULL CHECK (base_price_inr >= 0),
  mrp_inr NUMERIC(12, 2) CHECK (mrp_inr IS NULL OR mrp_inr >= base_price_inr),
  tax_rate_percent NUMERIC(5, 2) NOT NULL DEFAULT 0 CHECK (tax_rate_percent >= 0 AND tax_rate_percent <= 100),
  shelf_life_days INTEGER CHECK (shelf_life_days IS NULL OR shelf_life_days > 0),
  requires_cold_chain BOOLEAN NOT NULL DEFAULT FALSE,
  is_subscription_eligible BOOLEAN NOT NULL DEFAULT FALSE,
  is_preorder_eligible BOOLEAN NOT NULL DEFAULT FALSE,
  is_batch_order_eligible BOOLEAN NOT NULL DEFAULT FALSE,
  origin_region TEXT,
  supplier_traceability_notes TEXT,
  -- Organic/pesticide-free claims MUST NOT be auto-enabled; require verified badge + evidence.
  has_verified_organic_evidence BOOLEAN NOT NULL DEFAULT FALSE,
  approval_status public.verification_status NOT NULL DEFAULT 'pending',
  is_active BOOLEAN NOT NULL DEFAULT FALSE,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (seller_id, sku),
  UNIQUE (seller_id, slug)
);

CREATE INDEX idx_products_seller ON public.products(seller_id);
CREATE INDEX idx_products_category ON public.products(category_id);
CREATE INDEX idx_products_approval ON public.products(approval_status, is_active);

CREATE TABLE public.product_images (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  storage_path TEXT NOT NULL,
  alt_text TEXT,
  is_primary BOOLEAN NOT NULL DEFAULT FALSE,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_product_images_product ON public.product_images(product_id);

CREATE TABLE public.inventory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL UNIQUE REFERENCES public.products(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  available_quantity INTEGER NOT NULL DEFAULT 0 CHECK (available_quantity >= 0),
  reserved_quantity INTEGER NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
  low_stock_threshold INTEGER NOT NULL DEFAULT 5 CHECK (low_stock_threshold >= 0),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_inventory_seller ON public.inventory(seller_id);

CREATE TABLE public.product_batches (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  batch_code TEXT NOT NULL,
  manufactured_at DATE,
  harvested_at DATE,
  expires_at DATE,
  total_quantity INTEGER NOT NULL CHECK (total_quantity >= 0),
  available_quantity INTEGER NOT NULL CHECK (available_quantity >= 0 AND available_quantity <= total_quantity),
  min_batch_order_qty INTEGER CHECK (min_batch_order_qty IS NULL OR min_batch_order_qty > 0),
  preorder_opens_at TIMESTAMPTZ,
  preorder_closes_at TIMESTAMPTZ,
  inspection_status public.inspection_result NOT NULL DEFAULT 'pending',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (product_id, batch_code)
);

CREATE INDEX idx_product_batches_product ON public.product_batches(product_id);
CREATE INDEX idx_product_batches_expires ON public.product_batches(expires_at) WHERE expires_at IS NOT NULL;

CREATE TABLE public.quality_inspections (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  target_type public.inspection_target_type NOT NULL,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID REFERENCES public.products(id) ON DELETE CASCADE,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE CASCADE,
  verification_category public.verification_category NOT NULL,
  inspector_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  result public.inspection_result NOT NULL DEFAULT 'pending',
  score NUMERIC(5, 2) CHECK (score IS NULL OR (score >= 0 AND score <= 100)),
  checklist_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  inspection_notes TEXT,
  evidence_paths TEXT[] NOT NULL DEFAULT '{}',
  inspected_at TIMESTAMPTZ,
  expires_at TIMESTAMPTZ,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT chk_inspection_target CHECK (
    (target_type = 'seller_facility' AND product_id IS NULL AND batch_id IS NULL) OR
    (target_type = 'product' AND product_id IS NOT NULL) OR
    (target_type = 'product_batch' AND batch_id IS NOT NULL)
  )
);

CREATE INDEX idx_quality_inspections_seller ON public.quality_inspections(seller_id);
CREATE INDEX idx_quality_inspections_result ON public.quality_inspections(result);

CREATE TABLE public.lab_reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID REFERENCES public.products(id) ON DELETE CASCADE,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE CASCADE,
  lab_name TEXT NOT NULL,
  accreditation_id TEXT, -- e.g. NABL accreditation number
  report_number TEXT NOT NULL,
  tested_parameters JSONB NOT NULL DEFAULT '{}'::jsonb,
  storage_path TEXT NOT NULL, -- private Supabase Storage path
  sample_collected_at DATE,
  reported_at DATE NOT NULL,
  expires_at DATE,
  status public.verification_status NOT NULL DEFAULT 'pending',
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  review_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_lab_reports_seller ON public.lab_reports(seller_id);
CREATE INDEX idx_lab_reports_status ON public.lab_reports(status);

CREATE TABLE public.verification_badges (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  category public.verification_category NOT NULL,
  description TEXT NOT NULL,
  icon_name TEXT,
  requires_regulatory_document BOOLEAN NOT NULL DEFAULT TRUE,
  requires_lab_report BOOLEAN NOT NULL DEFAULT FALSE,
  requires_facility_inspection BOOLEAN NOT NULL DEFAULT FALSE,
  validity_days INTEGER NOT NULL DEFAULT 180 CHECK (validity_days > 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Strict evidence-backed badge awards: cannot award a badge without linking approved evidence.
CREATE TABLE public.awarded_verification_badges (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  badge_id UUID NOT NULL REFERENCES public.verification_badges(id) ON DELETE RESTRICT,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID REFERENCES public.products(id) ON DELETE CASCADE,
  quality_inspection_id UUID REFERENCES public.quality_inspections(id) ON DELETE RESTRICT,
  lab_report_id UUID REFERENCES public.lab_reports(id) ON DELETE RESTRICT,
  seller_document_id UUID REFERENCES public.seller_documents(id) ON DELETE RESTRICT,
  status public.verification_status NOT NULL DEFAULT 'approved',
  awarded_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  awarded_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL,
  revoked_reason TEXT,
  CONSTRAINT chk_badge_has_evidence CHECK (
    quality_inspection_id IS NOT NULL OR lab_report_id IS NOT NULL OR seller_document_id IS NOT NULL
  )
);

CREATE INDEX idx_awarded_badges_seller ON public.awarded_verification_badges(seller_id);
CREATE INDEX idx_awarded_badges_product ON public.awarded_verification_badges(product_id);
CREATE INDEX idx_awarded_badges_expires ON public.awarded_verification_badges(expires_at);

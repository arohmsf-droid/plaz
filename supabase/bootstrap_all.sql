-- PLAZ Complete Database Bootstrap (Migrations 00001-00014 + Seed)
-- Generated for single-run execution in Supabase Cloud SQL Editor.


-- >>>>>>>>>>>>>>>>>>>> 00001_extensions_and_enums.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00001: Extensions & Core Enum Types
-- Target: Supabase Cloud (PostgreSQL 15+ with PostGIS)
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;
CREATE EXTENSION IF NOT EXISTS postgis;
CREATE EXTENSION IF NOT EXISTS citext;

-- RBAC Roles
CREATE TYPE public.plaz_role AS ENUM (
  'super_admin',
  'admin',
  'ops_manager',
  'hub_manager',
  'quality_inspector',
  'verification_reviewer',
  'finance_manager',
  'support_agent',
  'seller',
  'customer',
  'delivery_partner'
);

CREATE TYPE public.account_status AS ENUM (
  'pending',
  'active',
  'suspended',
  'rejected'
);

CREATE TYPE public.verification_category AS ENUM (
  'fssai_regulatory',
  'lab_testing',
  'plaz_hygiene_process',
  'supplier_traceability'
);

CREATE TYPE public.verification_status AS ENUM (
  'pending',
  'under_review',
  'approved',
  'rejected',
  'expired',
  'revoked'
);

CREATE TYPE public.inspection_target_type AS ENUM (
  'seller_facility',
  'product',
  'product_batch'
);

CREATE TYPE public.inspection_result AS ENUM (
  'pending',
  'passed',
  'conditional_pass',
  'failed'
);

CREATE TYPE public.order_type AS ENUM (
  'standard',
  'pre_order',
  'batch_order',
  'subscription'
);

CREATE TYPE public.order_status AS ENUM (
  'pending_payment',
  'confirmed',
  'seller_preparing',
  'sent_to_origin_hub',
  'hub_received',
  'quality_checked',
  'in_transit',
  'at_destination_hub',
  'out_for_delivery',
  'delivered',
  'cancelled',
  'refunded'
);

CREATE TYPE public.payment_status AS ENUM (
  'initiated',
  'authorized',
  'captured',
  'failed',
  'refunded',
  'partially_refunded'
);

CREATE TYPE public.refund_status AS ENUM (
  'requested',
  'approved',
  'processing',
  'completed',
  'rejected',
  'failed'
);

CREATE TYPE public.settlement_status AS ENUM (
  'draft',
  'pending_approval',
  'approved',
  'processing',
  'settled',
  'on_hold',
  'failed'
);

CREATE TYPE public.delivery_scope AS ENUM (
  'same_city',
  'same_state',
  'interstate'
);

CREATE TYPE public.hub_type AS ENUM (
  'origin',
  'transit',
  'destination',
  'hybrid'
);

CREATE TYPE public.shipment_status AS ENUM (
  'scheduled',
  'awaiting_seller_dropoff',
  'received_at_origin_hub',
  'inspected',
  'consolidated',
  'in_transit',
  'received_at_destination_hub',
  'out_for_delivery',
  'delivered',
  'exception',
  'returned'
);

CREATE TYPE public.delivery_assignment_type AS ENUM (
  'pickup',
  'hub_transfer',
  'last_mile'
);

CREATE TYPE public.fee_type AS ENUM (
  'percentage',
  'fixed'
);

CREATE TYPE public.fee_target AS ENUM (
  'customer',
  'seller'
);

CREATE TYPE public.subscription_audience AS ENUM (
  'customer',
  'seller'
);

CREATE TYPE public.billing_interval AS ENUM (
  'monthly',
  'quarterly',
  'annual'
);

CREATE TYPE public.complaint_status AS ENUM (
  'open',
  'investigating',
  'awaiting_seller',
  'resolved',
  'closed',
  'rejected'
);


-- >>>>>>>>>>>>>>>>>>>> 00002_identity_and_rbac.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00002: Identity, RBAC, Customers, Sellers & KYC
-- Tables: users, user_roles, customers, customer_addresses, sellers,
--         seller_documents, seller_verifications
-- =============================================================================

-- Public profile mirror of auth.users
CREATE TABLE public.users (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email CITEXT UNIQUE NOT NULL,
  phone TEXT UNIQUE,
  full_name TEXT NOT NULL DEFAULT '',
  avatar_url TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  role public.plaz_role NOT NULL,
  assigned_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, role)
);

CREATE INDEX idx_user_roles_user_id ON public.user_roles(user_id);
CREATE INDEX idx_user_roles_role ON public.user_roles(role);

CREATE TABLE public.customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  status public.account_status NOT NULL DEFAULT 'active',
  default_city TEXT,
  default_state TEXT,
  marketing_opt_in BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.customer_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
  label TEXT NOT NULL DEFAULT 'Home',
  recipient_name TEXT NOT NULL,
  recipient_phone TEXT NOT NULL,
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  landmark TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  country_code TEXT NOT NULL DEFAULT 'IN',
  location GEOGRAPHY(POINT, 4326),
  is_default BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_customer_addresses_customer ON public.customer_addresses(customer_id);
CREATE INDEX idx_customer_addresses_location ON public.customer_addresses USING GIST(location);

CREATE TABLE public.sellers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  business_name TEXT NOT NULL,
  legal_entity_name TEXT,
  slug TEXT NOT NULL UNIQUE,
  description TEXT,
  status public.account_status NOT NULL DEFAULT 'pending',
  fssai_license_number TEXT CHECK (fssai_license_number IS NULL OR fssai_license_number ~ '^\d{14}$'),
  fssai_expires_at DATE,
  gstin TEXT CHECK (gstin IS NULL OR gstin ~ '^[0-9A-Z]{15}$'),
  business_phone TEXT NOT NULL,
  business_email CITEXT NOT NULL,
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  location GEOGRAPHY(POINT, 4326),
  -- Payout bank account metadata stored as tokenized/masked refs (full encrypted vault handled server-side)
  payout_account_last4 TEXT,
  payout_ifsc TEXT,
  payout_verified BOOLEAN NOT NULL DEFAULT FALSE,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_sellers_status ON public.sellers(status);
CREATE INDEX idx_sellers_city_state ON public.sellers(city, state);
CREATE INDEX idx_sellers_location ON public.sellers USING GIST(location);

CREATE TABLE public.seller_documents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  document_type TEXT NOT NULL, -- e.g. 'fssai_license', 'gst_certificate', 'pan', 'id_proof', 'facility_license'
  document_number TEXT,
  storage_path TEXT NOT NULL, -- private Supabase Storage bucket path
  mime_type TEXT NOT NULL,
  file_size_bytes BIGINT NOT NULL CHECK (file_size_bytes > 0),
  issued_at DATE,
  expires_at DATE,
  status public.verification_status NOT NULL DEFAULT 'pending',
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  rejection_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_seller_documents_seller ON public.seller_documents(seller_id);
CREATE INDEX idx_seller_documents_status ON public.seller_documents(status);
CREATE INDEX idx_seller_documents_expires ON public.seller_documents(expires_at) WHERE expires_at IS NOT NULL;

CREATE TABLE public.seller_verifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  category public.verification_category NOT NULL,
  status public.verification_status NOT NULL DEFAULT 'pending',
  assigned_inspector_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  summary_notes TEXT,
  verified_at TIMESTAMPTZ,
  expires_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_seller_verifications_seller ON public.seller_verifications(seller_id);
CREATE INDEX idx_seller_verifications_status ON public.seller_verifications(status);


-- >>>>>>>>>>>>>>>>>>>> 00003_catalog_and_verification.sql <<<<<<<<<<<<<<<<<<<<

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


-- >>>>>>>>>>>>>>>>>>>> 00004_commerce_and_subscriptions.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00004: Carts, Orders, Subscriptions, Reviews, Complaints
-- Tables: carts, cart_items, subscription_plans, subscriptions, orders,
--         order_items, subscription_orders, reviews, complaints, notifications
-- =============================================================================

CREATE TABLE public.carts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL UNIQUE REFERENCES public.customers(id) ON DELETE CASCADE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.cart_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  cart_id UUID NOT NULL REFERENCES public.carts(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE SET NULL,
  quantity INTEGER NOT NULL CHECK (quantity > 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (cart_id, product_id, batch_id)
);

CREATE TABLE public.subscription_plans (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  audience public.subscription_audience NOT NULL,
  billing_interval public.billing_interval NOT NULL,
  price_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (price_inr >= 0), -- 0 = free tier
  benefits_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.subscriptions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  plan_id UUID NOT NULL REFERENCES public.subscription_plans(id) ON DELETE RESTRICT,
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  customer_id UUID REFERENCES public.customers(id) ON DELETE CASCADE,
  seller_id UUID REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID REFERENCES public.products(id) ON DELETE SET NULL, -- optional product subscription
  quantity_per_cycle INTEGER CHECK (quantity_per_cycle IS NULL OR quantity_per_cycle > 0),
  status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('trial', 'active', 'paused', 'cancelled', 'expired')),
  current_period_start TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  current_period_end TIMESTAMPTZ NOT NULL,
  next_billing_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_subscriptions_user ON public.subscriptions(user_id);
CREATE INDEX idx_subscriptions_status ON public.subscriptions(status);

CREATE TABLE public.orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_number TEXT NOT NULL UNIQUE,
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  delivery_address_id UUID REFERENCES public.customer_addresses(id) ON DELETE SET NULL,
  delivery_address_snapshot JSONB NOT NULL,
  order_type public.order_type NOT NULL DEFAULT 'standard',
  status public.order_status NOT NULL DEFAULT 'pending_payment',
  currency TEXT NOT NULL DEFAULT 'INR',
  items_subtotal_inr NUMERIC(12, 2) NOT NULL CHECK (items_subtotal_inr >= 0),
  discount_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (discount_inr >= 0),
  platform_subsidy_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (platform_subsidy_inr >= 0),
  customer_platform_fee_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (customer_platform_fee_inr >= 0),
  customer_delivery_charge_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (customer_delivery_charge_inr >= 0),
  tax_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (tax_inr >= 0),
  grand_total_inr NUMERIC(12, 2) NOT NULL CHECK (grand_total_inr >= 0),
  requested_delivery_date DATE,
  notes TEXT,
  placed_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  cancelled_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_orders_customer ON public.orders(customer_id);
CREATE INDEX idx_orders_status ON public.orders(status);
CREATE INDEX idx_orders_created_at ON public.orders(created_at DESC);

CREATE TABLE public.order_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE SET NULL,
  product_name_snapshot TEXT NOT NULL,
  unit_price_inr NUMERIC(12, 2) NOT NULL CHECK (unit_price_inr >= 0),
  quantity INTEGER NOT NULL CHECK (quantity > 0),
  line_subtotal_inr NUMERIC(12, 2) NOT NULL CHECK (line_subtotal_inr >= 0),
  tax_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (tax_inr >= 0),
  commission_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (commission_inr >= 0),
  seller_platform_fee_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_platform_fee_inr >= 0),
  seller_delivery_share_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_delivery_share_inr >= 0),
  fulfilment_status public.order_status NOT NULL DEFAULT 'pending_payment',
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_order_items_order ON public.order_items(order_id);
CREATE INDEX idx_order_items_seller ON public.order_items(seller_id);

CREATE TABLE public.subscription_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  subscription_id UUID NOT NULL REFERENCES public.subscriptions(id) ON DELETE CASCADE,
  order_id UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE CASCADE,
  cycle_number INTEGER NOT NULL CHECK (cycle_number > 0),
  scheduled_for DATE NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.reviews (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_item_id UUID REFERENCES public.order_items(id) ON DELETE SET NULL,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
  rating SMALLINT NOT NULL CHECK (rating BETWEEN 1 AND 5),
  title TEXT,
  comment TEXT,
  is_verified_purchase BOOLEAN NOT NULL DEFAULT FALSE,
  is_visible BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_reviews_product ON public.reviews(product_id);
CREATE INDEX idx_reviews_seller ON public.reviews(seller_id);

CREATE TABLE public.complaints (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  ticket_number TEXT NOT NULL UNIQUE,
  order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,
  seller_id UUID REFERENCES public.sellers(id) ON DELETE SET NULL,
  category TEXT NOT NULL, -- e.g. 'quality', 'delivery', 'payment', 'refund', 'compliance'
  priority TEXT NOT NULL DEFAULT 'normal' CHECK (priority IN ('low', 'normal', 'high', 'urgent')),
  subject TEXT NOT NULL,
  description TEXT NOT NULL,
  status public.complaint_status NOT NULL DEFAULT 'open',
  assigned_to UUID REFERENCES public.users(id) ON DELETE SET NULL,
  resolution_notes TEXT,
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_complaints_status ON public.complaints(status);

CREATE TABLE public.notifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  channel TEXT NOT NULL DEFAULT 'in_app' CHECK (channel IN ('in_app', 'email', 'sms', 'push')),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  data_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  read_at TIMESTAMPTZ,
  sent_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_notifications_user_unread ON public.notifications(user_id, created_at DESC) WHERE read_at IS NULL;


-- >>>>>>>>>>>>>>>>>>>> 00005_logistics_and_delivery.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00005: Collection Hubs, Logistics Engine & Delivery Partners
-- Tables: collection_hubs, hub_inventory, delivery_partners,
--         logistics_rate_rules, logistics_shipments, delivery_assignments
-- =============================================================================

CREATE TABLE public.collection_hubs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  hub_type public.hub_type NOT NULL DEFAULT 'hybrid',
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  location GEOGRAPHY(POINT, 4326) NOT NULL,
  has_cold_storage BOOLEAN NOT NULL DEFAULT FALSE,
  capacity_kg NUMERIC(12, 2) NOT NULL DEFAULT 1000 CHECK (capacity_kg > 0),
  operating_hours_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  contact_phone TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_collection_hubs_city_state ON public.collection_hubs(city, state);
CREATE INDEX idx_collection_hubs_location ON public.collection_hubs USING GIST(location);

CREATE TABLE public.hub_inventory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  hub_id UUID NOT NULL REFERENCES public.collection_hubs(id) ON DELETE CASCADE,
  order_item_id UUID NOT NULL REFERENCES public.order_items(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE SET NULL,
  quantity INTEGER NOT NULL CHECK (quantity >= 0),
  condition_status TEXT NOT NULL DEFAULT 'received'
    CHECK (condition_status IN ('received', 'passed_inspection', 'damaged', 'quarantined', 'dispatched')),
  received_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  dispatched_at TIMESTAMPTZ,
  notes TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_hub_inventory_hub ON public.hub_inventory(hub_id);
CREATE INDEX idx_hub_inventory_condition ON public.hub_inventory(condition_status);

CREATE TABLE public.delivery_partners (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  partner_code TEXT NOT NULL UNIQUE,
  home_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  vehicle_type TEXT NOT NULL, -- e.g. 'bike', 'ev_van', 'refrigerated_van', 'truck'
  vehicle_registration TEXT,
  has_cold_box BOOLEAN NOT NULL DEFAULT FALSE,
  status public.account_status NOT NULL DEFAULT 'pending',
  is_available BOOLEAN NOT NULL DEFAULT FALSE,
  last_location GEOGRAPHY(POINT, 4326),
  last_location_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_delivery_partners_hub ON public.delivery_partners(home_hub_id);
CREATE INDEX idx_delivery_partners_location ON public.delivery_partners USING GIST(last_location);

-- Configurable logistics pricing engine (zero hardcoded prices)
CREATE TABLE public.logistics_rate_rules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  scope public.delivery_scope NOT NULL,
  category_id UUID REFERENCES public.product_categories(id) ON DELETE SET NULL,
  base_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (base_fee_inr >= 0),
  per_kg_rate_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (per_kg_rate_inr >= 0),
  per_km_rate_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (per_km_rate_inr >= 0),
  volumetric_divisor NUMERIC(10, 2) NOT NULL DEFAULT 5000 CHECK (volumetric_divisor > 0),
  hub_handling_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (hub_handling_fee_inr >= 0),
  last_mile_base_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (last_mile_base_fee_inr >= 0),
  cold_chain_surcharge_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (cold_chain_surcharge_inr >= 0),
  plaz_subsidy_ratio NUMERIC(5, 4) NOT NULL DEFAULT 0 CHECK (plaz_subsidy_ratio BETWEEN 0 AND 1),
  seller_share_ratio NUMERIC(5, 4) NOT NULL DEFAULT 0 CHECK (seller_share_ratio BETWEEN 0 AND 1),
  min_charge_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (min_charge_inr >= 0),
  max_charge_inr NUMERIC(10, 2) CHECK (max_charge_inr IS NULL OR max_charge_inr >= min_charge_inr),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  effective_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  effective_until TIMESTAMPTZ,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT chk_logistics_ratio_sum CHECK (plaz_subsidy_ratio + seller_share_ratio <= 1)
);

CREATE TABLE public.logistics_shipments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tracking_number TEXT NOT NULL UNIQUE,
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  origin_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  destination_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  rate_rule_id UUID REFERENCES public.logistics_rate_rules(id) ON DELETE SET NULL,
  scope public.delivery_scope NOT NULL,
  status public.shipment_status NOT NULL DEFAULT 'scheduled',
  actual_weight_kg NUMERIC(10, 3) NOT NULL CHECK (actual_weight_kg >= 0),
  volumetric_weight_kg NUMERIC(10, 3) NOT NULL DEFAULT 0 CHECK (volumetric_weight_kg >= 0),
  chargeable_weight_kg NUMERIC(10, 3) NOT NULL CHECK (chargeable_weight_kg >= 0),
  distance_km NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (distance_km >= 0),
  transport_mode TEXT, -- e.g. 'local_courier', 'reefer_truck', 'regional_carrier'
  external_carrier_name TEXT,
  external_awb TEXT,
  gross_logistics_cost_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (gross_logistics_cost_inr >= 0),
  plaz_subsidy_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (plaz_subsidy_inr >= 0),
  seller_share_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_share_inr >= 0),
  customer_delivery_charge_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (customer_delivery_charge_inr >= 0),
  seller_dropped_at TIMESTAMPTZ,
  origin_received_at TIMESTAMPTZ,
  destination_received_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_logistics_shipments_order ON public.logistics_shipments(order_id);
CREATE INDEX idx_logistics_shipments_status ON public.logistics_shipments(status);
CREATE INDEX idx_logistics_shipments_origin_hub ON public.logistics_shipments(origin_hub_id);
CREATE INDEX idx_logistics_shipments_dest_hub ON public.logistics_shipments(destination_hub_id);

CREATE TABLE public.delivery_assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id UUID NOT NULL REFERENCES public.logistics_shipments(id) ON DELETE CASCADE,
  delivery_partner_id UUID REFERENCES public.delivery_partners(id) ON DELETE SET NULL,
  assignment_type public.delivery_assignment_type NOT NULL,
  hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'assigned'
    CHECK (status IN ('assigned', 'accepted', 'picked_up', 'in_transit', 'completed', 'failed', 'cancelled')),
  assigned_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  partner_payout_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (partner_payout_inr >= 0),
  proof_of_delivery_path TEXT, -- private Storage path for POD photo/signature
  delivery_otp_verified BOOLEAN NOT NULL DEFAULT FALSE,
  pod_location GEOGRAPHY(POINT, 4326),
  pickup_confirmed_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_delivery_assignments_partner ON public.delivery_assignments(delivery_partner_id);
CREATE INDEX idx_delivery_assignments_shipment ON public.delivery_assignments(shipment_id);


-- >>>>>>>>>>>>>>>>>>>> 00006_commercial_and_audit.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00006: Commercial Rules, Regulated Payments, Ledger & Audit
-- Tables: platform_fees, seller_commissions, payments, refunds,
--         seller_settlements, financial_ledger_entries, system_settings, audit_logs
--
-- COMPLIANCE NOTE:
-- PLAZ intentionally does NOT include a customer cash-recharge wallet or
-- stored-value balance table. Customer payments are processed strictly via
-- regulated payment gateways.
-- =============================================================================

CREATE TABLE public.platform_fees (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  target public.fee_target NOT NULL,
  fee_type public.fee_type NOT NULL,
  value NUMERIC(12, 4) NOT NULL CHECK (value >= 0),
  min_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (min_fee_inr >= 0),
  max_fee_inr NUMERIC(10, 2) CHECK (max_fee_inr IS NULL OR max_fee_inr >= min_fee_inr),
  category_id UUID REFERENCES public.product_categories(id) ON DELETE SET NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  effective_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  effective_until TIMESTAMPTZ,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.seller_commissions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  category_id UUID REFERENCES public.product_categories(id) ON DELETE SET NULL,
  seller_id UUID REFERENCES public.sellers(id) ON DELETE CASCADE,
  commission_type public.fee_type NOT NULL,
  value NUMERIC(12, 4) NOT NULL CHECK (value >= 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  effective_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  effective_until TIMESTAMPTZ,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.payments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  gateway_name TEXT NOT NULL, -- e.g. 'razorpay', 'cashfree', 'stripe'
  gateway_order_id TEXT,
  gateway_payment_id TEXT UNIQUE,
  payment_method TEXT, -- e.g. 'upi', 'card', 'netbanking'
  amount_inr NUMERIC(12, 2) NOT NULL CHECK (amount_inr >= 0),
  currency TEXT NOT NULL DEFAULT 'INR',
  status public.payment_status NOT NULL DEFAULT 'initiated',
  gateway_response_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  captured_at TIMESTAMPTZ,
  failed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_payments_order ON public.payments(order_id);
CREATE INDEX idx_payments_status ON public.payments(status);

CREATE TABLE public.refunds (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  payment_id UUID NOT NULL REFERENCES public.payments(id) ON DELETE RESTRICT,
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  gateway_refund_id TEXT UNIQUE,
  amount_inr NUMERIC(12, 2) NOT NULL CHECK (amount_inr > 0),
  reason TEXT NOT NULL,
  status public.refund_status NOT NULL DEFAULT 'requested',
  requested_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  completed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_refunds_order ON public.refunds(order_id);

CREATE TABLE public.seller_settlements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_number TEXT NOT NULL UNIQUE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  period_start DATE NOT NULL,
  period_end DATE NOT NULL,
  gross_order_value_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  promotional_discounts_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  platform_subsidies_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  commissions_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  seller_platform_fees_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  seller_delivery_shares_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  refunds_deducted_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  adjustments_inr NUMERIC(14, 2) NOT NULL DEFAULT 0,
  net_payout_inr NUMERIC(14, 2) NOT NULL,
  status public.settlement_status NOT NULL DEFAULT 'draft',
  payout_reference TEXT,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  settled_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (period_end >= period_start)
);

CREATE INDEX idx_seller_settlements_seller ON public.seller_settlements(seller_id);
CREATE INDEX idx_seller_settlements_status ON public.seller_settlements(status);

-- Append-only financial ledger for reconciliation
CREATE TABLE public.financial_ledger_entries (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  entry_type TEXT NOT NULL, -- e.g. 'payment_capture', 'commission', 'platform_fee', 'delivery_charge', 'subsidy', 'refund', 'settlement_payout'
  direction TEXT NOT NULL CHECK (direction IN ('debit', 'credit')),
  account_scope TEXT NOT NULL, -- e.g. 'platform', 'seller', 'customer', 'logistics'
  seller_id UUID REFERENCES public.sellers(id) ON DELETE SET NULL,
  order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  payment_id UUID REFERENCES public.payments(id) ON DELETE SET NULL,
  settlement_id UUID REFERENCES public.seller_settlements(id) ON DELETE SET NULL,
  amount_inr NUMERIC(14, 2) NOT NULL CHECK (amount_inr >= 0),
  currency TEXT NOT NULL DEFAULT 'INR',
  description TEXT NOT NULL,
  metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_ledger_seller ON public.financial_ledger_entries(seller_id);
CREATE INDEX idx_ledger_order ON public.financial_ledger_entries(order_id);
CREATE INDEX idx_ledger_settlement ON public.financial_ledger_entries(settlement_id);

CREATE TABLE public.system_settings (
  key TEXT PRIMARY KEY,
  value_json JSONB NOT NULL,
  description TEXT,
  is_public BOOLEAN NOT NULL DEFAULT FALSE,
  updated_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Immutable administrative & security audit trail
CREATE TABLE public.audit_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  action TEXT NOT NULL,
  entity_table TEXT NOT NULL,
  entity_id TEXT,
  before_state JSONB,
  after_state JSONB,
  ip_address INET,
  user_agent TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_audit_logs_actor ON public.audit_logs(actor_user_id);
CREATE INDEX idx_audit_logs_entity ON public.audit_logs(entity_table, entity_id);
CREATE INDEX idx_audit_logs_created_at ON public.audit_logs(created_at DESC);


-- >>>>>>>>>>>>>>>>>>>> 00007_rls_policies.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00007: RBAC Helper Functions & Row Level Security (RLS)
-- Principle: Default-deny on all tables; least-privilege access per role.
-- =============================================================================

-- Security-definer helper functions (search_path locked to prevent hijacking)
CREATE OR REPLACE FUNCTION public.has_role(target_role public.plaz_role)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role = target_role
  );
$$;

CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.user_roles ur
    WHERE ur.user_id = auth.uid()
      AND ur.role IN (
        'super_admin',
        'admin',
        'ops_manager',
        'hub_manager',
        'quality_inspector',
        'verification_reviewer',
        'finance_manager',
        'support_agent'
      )
  );
$$;

CREATE OR REPLACE FUNCTION public.current_seller_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT s.id FROM public.sellers s WHERE s.user_id = auth.uid() LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.current_customer_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT c.id FROM public.customers c WHERE c.user_id = auth.uid() LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.current_delivery_partner_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT dp.id FROM public.delivery_partners dp WHERE dp.user_id = auth.uid() LIMIT 1;
$$;

-- Non-recursive cross-table ownership helpers to prevent RLS infinite recursion
CREATE OR REPLACE FUNCTION public.seller_has_order(target_order_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.order_items oi
    WHERE oi.order_id = target_order_id
      AND oi.seller_id = public.current_seller_id()
  );
$$;

CREATE OR REPLACE FUNCTION public.customer_owns_order(target_order_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.orders o
    WHERE o.id = target_order_id
      AND o.customer_id = public.current_customer_id()
  );
$$;

CREATE OR REPLACE FUNCTION public.partner_assigned_to_shipment(target_shipment_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.delivery_assignments da
    WHERE da.shipment_id = target_shipment_id
      AND da.delivery_partner_id = public.current_delivery_partner_id()
  );
$$;

-- Enable RLS on every public table
ALTER TABLE public.users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.customer_addresses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sellers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_verifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_images ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.quality_inspections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lab_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.verification_badges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.awarded_verification_badges ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.carts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cart_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.collection_hubs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hub_inventory ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_partners ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.logistics_rate_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.logistics_shipments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.delivery_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_fees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_commissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_settlements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.financial_ledger_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.system_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;

-- users
CREATE POLICY users_select_own_or_admin ON public.users
  FOR SELECT USING (id = auth.uid() OR public.is_admin());
CREATE POLICY users_update_own ON public.users
  FOR UPDATE USING (id = auth.uid()) WITH CHECK (id = auth.uid());

-- user_roles (only super_admin/admin mutate; users can read own roles)
CREATE POLICY user_roles_select_own_or_admin ON public.user_roles
  FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
CREATE POLICY user_roles_manage_super_admin ON public.user_roles
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

-- customers & addresses
CREATE POLICY customers_own_or_admin ON public.customers
  FOR ALL USING (user_id = auth.uid() OR public.is_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_admin());
CREATE POLICY customer_addresses_own_or_admin ON public.customer_addresses
  FOR ALL USING (customer_id = public.current_customer_id() OR public.is_admin())
  WITH CHECK (customer_id = public.current_customer_id() OR public.is_admin());

-- sellers & KYC documents
CREATE POLICY sellers_public_read_active ON public.sellers
  FOR SELECT USING (status = 'active' OR user_id = auth.uid() OR public.is_admin());
CREATE POLICY sellers_update_own_or_admin ON public.sellers
  FOR UPDATE USING (user_id = auth.uid() OR public.is_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_admin());
CREATE POLICY sellers_insert_authenticated ON public.sellers
  FOR INSERT WITH CHECK (user_id = auth.uid() OR public.is_admin());

CREATE POLICY seller_documents_own_or_admin ON public.seller_documents
  FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY seller_verifications_read ON public.seller_verifications
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY seller_verifications_admin_write ON public.seller_verifications
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

-- catalog & public verification badges
CREATE POLICY categories_read_all ON public.product_categories
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY categories_admin_write ON public.product_categories
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

CREATE POLICY products_read_active_or_owner ON public.products
  FOR SELECT USING (
    (is_active = TRUE AND approval_status = 'approved')
    OR seller_id = public.current_seller_id()
    OR public.is_admin()
  );
CREATE POLICY products_seller_write ON public.products
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY products_seller_update ON public.products
  FOR UPDATE USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY product_images_read ON public.product_images
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id
        AND (
          (p.is_active = TRUE AND p.approval_status = 'approved')
          OR p.seller_id = public.current_seller_id()
          OR public.is_admin()
        )
    )
  );
CREATE POLICY product_images_manage ON public.product_images
  FOR ALL USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id AND (p.seller_id = public.current_seller_id() OR public.is_admin())
    )
  );

CREATE POLICY inventory_read ON public.inventory
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY inventory_manage ON public.inventory
  FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY product_batches_read ON public.product_batches
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY product_batches_manage ON public.product_batches
  FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

-- quality & badges
CREATE POLICY inspections_read ON public.quality_inspections
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY inspections_admin_write ON public.quality_inspections
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

CREATE POLICY lab_reports_read ON public.lab_reports
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY lab_reports_seller_insert ON public.lab_reports
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY lab_reports_admin_update ON public.lab_reports
  FOR UPDATE USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

CREATE POLICY verification_badges_public_read ON public.verification_badges
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY verification_badges_admin_write ON public.verification_badges
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

CREATE POLICY awarded_badges_public_read ON public.awarded_verification_badges
  FOR SELECT USING (status = 'approved' OR seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY awarded_badges_admin_write ON public.awarded_verification_badges
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

-- carts & orders
CREATE POLICY carts_own ON public.carts
  FOR ALL USING (customer_id = public.current_customer_id() OR public.is_admin())
  WITH CHECK (customer_id = public.current_customer_id() OR public.is_admin());
CREATE POLICY cart_items_own ON public.cart_items
  FOR ALL USING (
    EXISTS (
      SELECT 1 FROM public.carts c
      WHERE c.id = cart_id AND (c.customer_id = public.current_customer_id() OR public.is_admin())
    )
  );

CREATE POLICY subscription_plans_read ON public.subscription_plans
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY subscription_plans_admin ON public.subscription_plans
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

CREATE POLICY subscriptions_own_or_admin ON public.subscriptions
  FOR SELECT USING (user_id = auth.uid() OR public.is_admin());

CREATE POLICY orders_read ON public.orders
  FOR SELECT USING (
    customer_id = public.current_customer_id()
    OR public.is_admin()
    OR public.seller_has_order(id)
  );
CREATE POLICY orders_admin_manage ON public.orders
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

CREATE POLICY order_items_read ON public.order_items
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.is_admin()
    OR public.customer_owns_order(order_id)
  );

CREATE POLICY subscription_orders_read ON public.subscription_orders
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (SELECT 1 FROM public.subscriptions s WHERE s.id = subscription_id AND s.user_id = auth.uid())
  );

CREATE POLICY reviews_read ON public.reviews
  FOR SELECT USING (is_visible = TRUE OR customer_id = public.current_customer_id() OR public.is_admin());
CREATE POLICY reviews_customer_insert ON public.reviews
  FOR INSERT WITH CHECK (customer_id = public.current_customer_id());

CREATE POLICY complaints_read ON public.complaints
  FOR SELECT USING (
    customer_id = public.current_customer_id()
    OR seller_id = public.current_seller_id()
    OR public.is_admin()
  );
CREATE POLICY complaints_create ON public.complaints
  FOR INSERT WITH CHECK (
    customer_id = public.current_customer_id()
    OR seller_id = public.current_seller_id()
    OR public.is_admin()
  );
CREATE POLICY complaints_admin_update ON public.complaints
  FOR UPDATE USING (public.is_admin()) WITH CHECK (public.is_admin());

CREATE POLICY notifications_own ON public.notifications
  FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
CREATE POLICY notifications_mark_read ON public.notifications
  FOR UPDATE USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());

-- logistics & delivery
CREATE POLICY hubs_read ON public.collection_hubs
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY hubs_admin_write ON public.collection_hubs
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

CREATE POLICY hub_inventory_admin_ops ON public.hub_inventory
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

CREATE POLICY delivery_partners_own_or_admin ON public.delivery_partners
  FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
CREATE POLICY delivery_partners_admin_write ON public.delivery_partners
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

CREATE POLICY logistics_rules_read ON public.logistics_rate_rules
  FOR SELECT USING (public.is_admin() OR auth.role() = 'authenticated');
CREATE POLICY logistics_rules_admin_write ON public.logistics_rate_rules
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

CREATE POLICY shipments_read ON public.logistics_shipments
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.is_admin()
    OR public.partner_assigned_to_shipment(id)
    OR public.customer_owns_order(order_id)
  );
CREATE POLICY shipments_admin_write ON public.logistics_shipments
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

CREATE POLICY delivery_assignments_read ON public.delivery_assignments
  FOR SELECT USING (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin());
CREATE POLICY delivery_assignments_partner_update ON public.delivery_assignments
  FOR UPDATE USING (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin())
  WITH CHECK (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin());

-- commercial, finance & audit
CREATE POLICY platform_fees_read ON public.platform_fees
  FOR SELECT USING (public.is_admin());
CREATE POLICY platform_fees_admin ON public.platform_fees
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

CREATE POLICY seller_commissions_read ON public.seller_commissions
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY seller_commissions_admin ON public.seller_commissions
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

CREATE POLICY payments_read ON public.payments
  FOR SELECT USING (customer_id = public.current_customer_id() OR public.is_admin());

CREATE POLICY refunds_read ON public.refunds
  FOR SELECT USING (
    public.is_admin()
    OR public.customer_owns_order(order_id)
  );

CREATE POLICY seller_settlements_read ON public.seller_settlements
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY seller_settlements_finance_write ON public.seller_settlements
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

CREATE POLICY ledger_read_finance_or_owner ON public.financial_ledger_entries
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR public.has_role('super_admin')
    OR public.has_role('admin')
    OR public.has_role('finance_manager')
  );

CREATE POLICY system_settings_read ON public.system_settings
  FOR SELECT USING (is_public = TRUE OR public.is_admin());
CREATE POLICY system_settings_admin_write ON public.system_settings
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

-- audit_logs: readable by admin/super_admin only; immutable (no UPDATE/DELETE policies)
CREATE POLICY audit_logs_read_admin ON public.audit_logs
  FOR SELECT USING (public.has_role('super_admin') OR public.has_role('admin'));


-- >>>>>>>>>>>>>>>>>>>> 00008_triggers_and_functions.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00008: Triggers, Audit Protection & Auth Sync
-- =============================================================================

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

-- Apply updated_at triggers across mutable tables
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'users', 'customers', 'customer_addresses', 'sellers', 'seller_documents',
    'seller_verifications', 'product_categories', 'products', 'inventory',
    'product_batches', 'quality_inspections', 'lab_reports', 'verification_badges',
    'carts', 'cart_items', 'subscription_plans', 'subscriptions', 'orders',
    'order_items', 'reviews', 'complaints', 'collection_hubs', 'hub_inventory',
    'delivery_partners', 'logistics_rate_rules', 'logistics_shipments',
    'delivery_assignments', 'platform_fees', 'seller_commissions', 'payments',
    'refunds', 'seller_settlements'
  ]
  LOOP
    EXECUTE format(
      'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

-- Automatically sync new Supabase Auth user to public.users
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, phone)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
    NEW.phone
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_auth_user();

-- Prevent tampering with immutable audit logs and financial ledger entries
CREATE OR REPLACE FUNCTION public.prevent_immutable_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Records in % are immutable and cannot be updated or deleted.', TG_TABLE_NAME;
END;
$$;

CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_immutable_mutation();

CREATE TRIGGER trg_financial_ledger_immutable
  BEFORE UPDATE OR DELETE ON public.financial_ledger_entries
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_immutable_mutation();

-- Generic audit logger for sensitive administrative tables
CREATE OR REPLACE FUNCTION public.log_admin_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    auth.uid(),
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(NEW.id::TEXT, OLD.id::TEXT),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'user_roles', 'sellers', 'seller_verifications', 'awarded_verification_badges',
    'logistics_rate_rules', 'platform_fees', 'seller_commissions', 'seller_settlements',
    'refunds'
  ]
  LOOP
    EXECUTE format(
      'CREATE TRIGGER trg_%I_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();',
      tbl, tbl
    );
  END LOOP;
END;
$$;


-- >>>>>>>>>>>>>>>>>>>> 00009_security_hardening.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00009: Column-Level Security Guards & Badge Evidence Triggers
-- Prevents privilege escalation by non-admin owners and guarantees verification
-- badges cannot be awarded against pending/rejected/expired evidence.
-- =============================================================================

-- 1. Protect privileged columns on public.sellers
CREATE OR REPLACE FUNCTION public.guard_seller_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending';
      NEW.payout_verified := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval or payout verification fields.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sellers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.sellers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_seller_privileged_columns();

-- 2. Protect approval columns on public.seller_documents
CREATE OR REPLACE FUNCTION public.guard_seller_document_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending';
      NEW.reviewed_by := NULL;
      NEW.reviewed_at := NULL;
      NEW.rejection_reason := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
         OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
         OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason THEN
        RAISE EXCEPTION 'Only compliance/admin reviewers may modify document verification status.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_seller_documents_guard_privileged
  BEFORE INSERT OR UPDATE ON public.seller_documents
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_seller_document_columns();

-- 3. Protect approval & organic claim columns on public.products
CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.approval_status := 'pending';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/admin reviewers may approve products or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_products_guard_privileged
  BEFORE INSERT OR UPDATE ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_product_privileged_columns();

-- 4. Protect status on public.customers
CREATE OR REPLACE FUNCTION public.guard_customer_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'active';
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Only PLAZ administrators may change customer account status.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_customers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.customers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_customer_privileged_columns();

-- 5. Lock marketplace.wallet_enabled = false pending regulatory compliance review
CREATE OR REPLACE FUNCTION public.guard_wallet_setting()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.key = 'marketplace.wallet_enabled' AND NEW.value_json::TEXT <> 'false' THEN
    RAISE EXCEPTION 'Customer stored-value wallet is locked pending regulatory compliance review.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_system_settings_wallet_lock
  BEFORE INSERT OR UPDATE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_wallet_setting();

-- 6. Strictly validate evidence when awarding a verification badge
CREATE OR REPLACE FUNCTION public.validate_awarded_badge_evidence()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_badge public.verification_badges%ROWTYPE;
  v_doc_ok BOOLEAN := FALSE;
  v_lab_ok BOOLEAN := FALSE;
  v_insp_ok BOOLEAN := FALSE;
BEGIN
  IF NEW.status <> 'approved' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_badge FROM public.verification_badges WHERE id = NEW.badge_id;
  IF NOT FOUND OR NOT v_badge.is_active THEN
    RAISE EXCEPTION 'Badge definition not found or inactive.';
  END IF;

  IF NEW.seller_document_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_doc_ok
      FROM public.seller_documents
     WHERE id = NEW.seller_document_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.lab_report_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_lab_ok
      FROM public.lab_reports
     WHERE id = NEW.lab_report_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.quality_inspection_id IS NOT NULL THEN
    SELECT (result = 'passed' AND (expires_at IS NULL OR expires_at > NOW()))
      INTO v_insp_ok
      FROM public.quality_inspections
     WHERE id = NEW.quality_inspection_id AND seller_id = NEW.seller_id;
  END IF;

  IF v_badge.requires_regulatory_document AND NOT COALESCE(v_doc_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired regulatory document.', v_badge.code;
  END IF;

  IF v_badge.requires_lab_report AND NOT COALESCE(v_lab_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired lab report.', v_badge.code;
  END IF;

  IF v_badge.requires_facility_inspection AND NOT COALESCE(v_insp_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires a passed, unexpired quality inspection.', v_badge.code;
  END IF;

  IF NEW.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Badge expiry date must be in the future.';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_awarded_badges_validate_evidence
  BEFORE INSERT OR UPDATE ON public.awarded_verification_badges
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_awarded_badge_evidence();


-- >>>>>>>>>>>>>>>>>>>> 00010_storage_buckets_and_policies.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00010: Supabase Storage Buckets & Object RLS Policies
-- Private buckets for KYC, lab reports, inspections & POD. Public read only
-- for approved product media.
-- =============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('seller-kyc-docs', 'seller-kyc-docs', FALSE, 10485760, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('lab-reports', 'lab-reports', FALSE, 15728640, ARRAY['application/pdf', 'image/jpeg', 'image/png']),
  ('inspection-evidence', 'inspection-evidence', FALSE, 15728640, ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf']),
  ('proof-of-delivery', 'proof-of-delivery', FALSE, 10485760, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('product-images', 'product-images', TRUE, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;

-- Object convention: <owner_seller_id_or_partner_id>/<filename>

-- seller-kyc-docs (private)
CREATE POLICY storage_kyc_owner_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-kyc-docs'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_kyc_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'seller-kyc-docs'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin')
      OR public.has_role('admin')
      OR public.has_role('quality_inspector')
    )
  );

-- lab-reports (private)
CREATE POLICY storage_lab_owner_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'lab-reports'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_lab_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'lab-reports'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin')
      OR public.has_role('admin')
      OR public.has_role('quality_inspector')
    )
  );

-- inspection-evidence (private)
CREATE POLICY storage_inspection_write ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'inspection-evidence'
    AND (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  );
CREATE POLICY storage_inspection_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'inspection-evidence'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );

-- proof-of-delivery (private)
CREATE POLICY storage_pod_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'proof-of-delivery'
    AND (
      (storage.foldername(name))[1] = public.current_delivery_partner_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_pod_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'proof-of-delivery'
    AND (
      (storage.foldername(name))[1] = public.current_delivery_partner_id()::TEXT
      OR public.is_admin()
    )
  );

-- product-images (public read, owner/admin write)
CREATE POLICY storage_product_images_public_read ON storage.objects
  FOR SELECT USING (bucket_id = 'product-images');
CREATE POLICY storage_product_images_owner_write ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-images'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_product_images_owner_delete ON storage.objects
  FOR DELETE USING (
    bucket_id = 'product-images'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );


-- >>>>>>>>>>>>>>>>>>>> 00011_master_brief_extensions.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00011: Master Brief Extensions (Additive â€” Zero Data Loss)
-- Adds:
--   - Product-specific verification tags (Base, Gold, Organic) + append-only events
--   - Seller agreements & lifecycle extensions
--   - Dated seller offers, pack variants, base-unit capacity, reservations & schedules
--   - Multi-seller order fulfilment groups, seller acceptance & reminder timeline
--   - 5-10 min rapid recovery & automatic equivalent-seller replacement engine
--   - Batch recalls & affected inventory/order tracking
--   - PLAZ Knowledge & Guidance Centre (public vs confidential internal SOPs)
--   - Maker-checker approvals, idempotency keys, AI advisory logs, background jobs
-- =============================================================================

-- Extended roles ('hub_manager', 'verification_reviewer') are now defined directly
-- in 00001_extensions_and_enums.sql to prevent PostgreSQL 55P04 enum transaction errors
-- during fresh single-run bootstrap execution.

-- Extended lifecycles
CREATE TYPE public.seller_lifecycle_status AS ENUM (
  'draft',
  'submitted',
  'under_review',
  'more_info_required',
  'approved',
  'restricted',
  'suspended',
  'rejected',
  'closed'
);

CREATE TYPE public.product_lifecycle_status AS ENUM (
  'draft',
  'submitted',
  'under_review',
  'published',
  'paused',
  'rejected',
  'delisted',
  'archived'
);

CREATE TYPE public.product_tag_tier AS ENUM (
  'base',
  'gold',
  'organic'
);

CREATE TYPE public.offer_status AS ENUM (
  'draft',
  'scheduled',
  'open',
  'sold_out',
  'closed_deadline',
  'confirmed_for_prep',
  'in_preparation',
  'ready_for_handover',
  'fulfilment_in_progress',
  'completed',
  'cancelled',
  'suspended'
);

CREATE TYPE public.acceptance_status AS ENUM (
  'pending',
  'accepted',
  'partially_accepted',
  'rejected',
  'overdue',
  'recovery_in_progress',
  'replacement_offered',
  'replaced',
  'cancelled_refunded'
);

CREATE TYPE public.pack_mode AS ENUM (
  'standard_only',
  'multi_predefined',
  'custom_within_limits'
);

-- -----------------------------------------------------------------------------
-- 1. Seller Lifecycle & Agreement Versioning (Â§3)
-- -----------------------------------------------------------------------------
ALTER TABLE public.sellers
  ADD COLUMN IF NOT EXISTS lifecycle_status public.seller_lifecycle_status NOT NULL DEFAULT 'draft',
  ADD COLUMN IF NOT EXISTS is_custom_pack_friendly BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS reliability_score NUMERIC(5, 2) NOT NULL DEFAULT 100 CHECK (reliability_score BETWEEN 0 AND 100),
  ADD COLUMN IF NOT EXISTS avg_acceptance_minutes NUMERIC(6, 2),
  ADD COLUMN IF NOT EXISTS operating_hours_json JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE TABLE public.seller_agreements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  agreement_type TEXT NOT NULL, -- 'seller_terms', 'commission_schedule', 'quality_policy'
  policy_version TEXT NOT NULL,
  accepted_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  accepted_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  ip_address INET,
  metadata_json JSONB NOT NULL DEFAULT '{}'::jsonb
);

CREATE INDEX idx_seller_agreements_seller ON public.seller_agreements(seller_id);

-- -----------------------------------------------------------------------------
-- 2. Product Lifecycle, Material Change Re-review & Pack Flexibility (Â§3, Â§9)
-- -----------------------------------------------------------------------------
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS lifecycle_status public.product_lifecycle_status NOT NULL DEFAULT 'draft',
  ADD COLUMN IF NOT EXISTS ingredients TEXT,
  ADD COLUMN IF NOT EXISTS allergens TEXT,
  ADD COLUMN IF NOT EXISTS nutrition_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  ADD COLUMN IF NOT EXISTS storage_instructions TEXT,
  ADD COLUMN IF NOT EXISTS base_unit TEXT NOT NULL DEFAULT 'kg', -- e.g. 'kg', 'litre', 'piece', 'box'
  ADD COLUMN IF NOT EXISTS pack_mode public.pack_mode NOT NULL DEFAULT 'standard_only',
  ADD COLUMN IF NOT EXISTS allow_custom_pack BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS custom_pack_min_qty NUMERIC(10, 3),
  ADD COLUMN IF NOT EXISTS custom_pack_max_qty NUMERIC(10, 3),
  ADD COLUMN IF NOT EXISTS custom_pack_step NUMERIC(10, 3),
  ADD COLUMN IF NOT EXISTS requires_rereview BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS material_change_note TEXT;

-- -----------------------------------------------------------------------------
-- 3. Product-Specific Verification Tags: Base, Gold, Organic (Â§4)
--    NOT seller-wide badges. Append-only tag event audit trail.
-- -----------------------------------------------------------------------------
CREATE TABLE public.product_tag_definitions (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tag_tier public.product_tag_tier NOT NULL UNIQUE,
  display_name TEXT NOT NULL,
  scope_explanation TEXT NOT NULL,
  criteria_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  requires_independent_evidence BOOLEAN NOT NULL DEFAULT TRUE,
  does_not_imply_govt_endorsement BOOLEAN NOT NULL DEFAULT TRUE,
  validity_days INTEGER NOT NULL DEFAULT 180 CHECK (validity_days > 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.product_tag_applications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  requested_tag public.product_tag_tier NOT NULL,
  evidence_doc_ids UUID[] NOT NULL DEFAULT '{}',
  lab_report_ids UUID[] NOT NULL DEFAULT '{}',
  inspection_ids UUID[] NOT NULL DEFAULT '{}',
  applicant_notes TEXT,
  status public.verification_status NOT NULL DEFAULT 'pending',
  reviewer_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewer_notes TEXT,
  decided_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_product_tag_apps_product ON public.product_tag_applications(product_id);
CREATE INDEX idx_product_tag_apps_status ON public.product_tag_applications(status);

-- Active tags per product (tag removal deletes/deactivates ONLY tag, NOT product listing!)
CREATE TABLE public.product_active_tags (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  tag_tier public.product_tag_tier NOT NULL,
  application_id UUID REFERENCES public.product_tag_applications(id) ON DELETE SET NULL,
  evidence_ref_summary TEXT NOT NULL,
  assigned_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  assigned_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE (product_id, tag_tier)
);

CREATE INDEX idx_product_active_tags_product ON public.product_active_tags(product_id) WHERE is_active = TRUE;
CREATE INDEX idx_product_active_tags_tier ON public.product_active_tags(tag_tier) WHERE is_active = TRUE;

-- Immutable append-only product tag decision & removal log
CREATE TABLE public.product_tag_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  tag_tier public.product_tag_tier NOT NULL,
  event_type TEXT NOT NULL CHECK (event_type IN ('applied', 'approved', 'rejected', 'more_info_requested', 'suspended', 'revoked', 'removed', 'expired')),
  actor_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reason TEXT NOT NULL,
  evidence_snapshot_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_product_tag_events_product ON public.product_tag_events(product_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 4. Core Pre-Order & Dated Daily Capacity Marketplace (Â§6)
-- -----------------------------------------------------------------------------
CREATE TABLE public.offer_recurring_schedules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  days_of_week SMALLINT[] NOT NULL DEFAULT '{1,2,3,4,5,6,7}', -- 1=Mon..7=Sun
  default_capacity_base NUMERIC(12, 3) NOT NULL CHECK (default_capacity_base > 0),
  base_unit TEXT NOT NULL DEFAULT 'kg',
  order_open_offset_hours INTEGER NOT NULL DEFAULT 48,
  order_deadline_time TIME NOT NULL DEFAULT '20:00',
  seller_acceptance_window_minutes INTEGER NOT NULL DEFAULT 30 CHECK (seller_acceptance_window_minutes > 0),
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.seller_product_offers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  schedule_id UUID REFERENCES public.offer_recurring_schedules(id) ON DELETE SET NULL,
  fulfilment_date DATE NOT NULL,
  production_window TEXT,
  timezone TEXT NOT NULL DEFAULT 'Asia/Kolkata',
  order_opens_at TIMESTAMPTZ NOT NULL,
  customer_order_deadline TIMESTAMPTZ NOT NULL,
  seller_acceptance_deadline TIMESTAMPTZ NOT NULL,
  base_unit TEXT NOT NULL DEFAULT 'kg',
  total_capacity_base NUMERIC(12, 3) NOT NULL CHECK (total_capacity_base >= 0),
  reserved_capacity_base NUMERIC(12, 3) NOT NULL DEFAULT 0 CHECK (reserved_capacity_base >= 0),
  confirmed_capacity_base NUMERIC(12, 3) NOT NULL DEFAULT 0 CHECK (confirmed_capacity_base >= 0),
  cancelled_capacity_base NUMERIC(12, 3) NOT NULL DEFAULT 0 CHECK (cancelled_capacity_base >= 0),
  pack_mode public.pack_mode NOT NULL DEFAULT 'standard_only',
  handover_method TEXT NOT NULL DEFAULT 'seller_to_hub' CHECK (handover_method IN ('seller_to_hub', 'hub_pickup', 'direct_delivery')),
  origin_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  service_postal_codes TEXT[] NOT NULL DEFAULT '{}',
  lead_time_hours INTEGER NOT NULL DEFAULT 12 CHECK (lead_time_hours >= 0),
  cancellation_policy TEXT,
  customer_notes TEXT,
  status public.offer_status NOT NULL DEFAULT 'draft',
  continuation_prompt_status TEXT NOT NULL DEFAULT 'pending'
    CHECK (continuation_prompt_status IN ('pending', 'continued', 'edited', 'stopped')),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (customer_order_deadline > order_opens_at),
  CHECK (seller_acceptance_deadline >= customer_order_deadline),
  CHECK (reserved_capacity_base + confirmed_capacity_base <= total_capacity_base)
);

CREATE INDEX idx_offers_seller_date ON public.seller_product_offers(seller_id, fulfilment_date);
CREATE INDEX idx_offers_product_status ON public.seller_product_offers(product_id, status, fulfilment_date);
CREATE INDEX idx_offers_deadline ON public.seller_product_offers(customer_order_deadline);

CREATE TABLE public.offer_pack_variants (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_id UUID NOT NULL REFERENCES public.seller_product_offers(id) ON DELETE CASCADE,
  label TEXT NOT NULL, -- e.g. '250g pack', '500g pack', '1kg pack'
  pack_size_base NUMERIC(10, 3) NOT NULL CHECK (pack_size_base > 0), -- converts to offer base_unit (e.g. 0.25)
  price_inr NUMERIC(12, 2) NOT NULL CHECK (price_inr >= 0),
  min_order_qty INTEGER NOT NULL DEFAULT 1 CHECK (min_order_qty > 0),
  max_order_qty INTEGER NOT NULL DEFAULT 50 CHECK (max_order_qty >= min_order_qty),
  is_custom_pack BOOLEAN NOT NULL DEFAULT FALSE,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_offer_variants_offer ON public.offer_pack_variants(offer_id);

CREATE TABLE public.offer_capacity_reservations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_id UUID NOT NULL REFERENCES public.seller_product_offers(id) ON DELETE CASCADE,
  variant_id UUID REFERENCES public.offer_pack_variants(id) ON DELETE SET NULL,
  order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  customer_id UUID REFERENCES public.customers(id) ON DELETE SET NULL,
  idempotency_key TEXT NOT NULL UNIQUE,
  units_requested INTEGER NOT NULL CHECK (units_requested > 0),
  capacity_base_reserved NUMERIC(12, 3) NOT NULL CHECK (capacity_base_reserved > 0),
  purpose TEXT NOT NULL DEFAULT 'checkout' CHECK (purpose IN ('checkout', 'replacement_provisional')),
  status TEXT NOT NULL DEFAULT 'reserved'
    CHECK (status IN ('reserved', 'confirmed', 'released', 'expired', 'exception_oversold')),
  expires_at TIMESTAMPTZ NOT NULL,
  released_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_reservations_offer_status ON public.offer_capacity_reservations(offer_id, status);
CREATE INDEX idx_reservations_expires ON public.offer_capacity_reservations(expires_at) WHERE status = 'reserved';

CREATE TABLE public.offer_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  offer_id UUID NOT NULL REFERENCES public.seller_product_offers(id) ON DELETE CASCADE,
  actor_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  event_type TEXT NOT NULL,
  reason TEXT,
  before_json JSONB,
  after_json JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_offer_events_offer ON public.offer_events(offer_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 5. Fulfilment Groups, Customer Replacement Consent, Acceptance & Recovery (Â§7, Â§8)
-- -----------------------------------------------------------------------------
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS allow_equivalent_replacement BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS replacement_consent_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS commission_snapshot_json JSONB NOT NULL DEFAULT '{}'::jsonb;

CREATE TABLE public.order_fulfilment_groups (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  original_seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  offer_id UUID REFERENCES public.seller_product_offers(id) ON DELETE SET NULL,
  fulfilment_date DATE,
  customer_order_deadline TIMESTAMPTZ,
  seller_acceptance_deadline TIMESTAMPTZ,
  acceptance_status public.acceptance_status NOT NULL DEFAULT 'pending',
  allow_auto_replacement BOOLEAN NOT NULL DEFAULT FALSE,
  required_tag_tier public.product_tag_tier,
  requires_organic_evidence BOOLEAN NOT NULL DEFAULT FALSE,
  accepted_at TIMESTAMPTZ,
  rejected_reason TEXT,
  recovery_started_at TIMESTAMPTZ,
  recovery_resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_fulfilment_groups_order ON public.order_fulfilment_groups(order_id);
CREATE INDEX idx_fulfilment_groups_status ON public.order_fulfilment_groups(acceptance_status, seller_acceptance_deadline);

CREATE TABLE public.seller_acceptance_reminders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id UUID NOT NULL REFERENCES public.order_fulfilment_groups(id) ON DELETE CASCADE,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  channel TEXT NOT NULL CHECK (channel IN ('in_app', 'push', 'sms', 'whatsapp', 'email')),
  reminder_stage TEXT NOT NULL, -- 'initial', 't_minus_15m', 't_minus_5m', 'overdue_escalation'
  sent_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  delivered_at TIMESTAMPTZ,
  acknowledged_at TIMESTAMPTZ,
  response TEXT
);

CREATE INDEX idx_acceptance_reminders_group ON public.seller_acceptance_reminders(group_id);

CREATE TABLE public.replacement_offers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  group_id UUID NOT NULL REFERENCES public.order_fulfilment_groups(id) ON DELETE CASCADE,
  candidate_seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  candidate_offer_id UUID NOT NULL REFERENCES public.seller_product_offers(id) ON DELETE RESTRICT,
  provisional_reservation_id UUID REFERENCES public.offer_capacity_reservations(id) ON DELETE SET NULL,
  rank_score NUMERIC(8, 3) NOT NULL DEFAULT 0,
  match_reasons_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  is_strictly_equivalent BOOLEAN NOT NULL DEFAULT FALSE,
  requires_customer_approval BOOLEAN NOT NULL DEFAULT FALSE,
  max_customer_price_inr NUMERIC(12, 2) NOT NULL,
  offered_price_inr NUMERIC(12, 2) NOT NULL,
  offered_pack_label TEXT NOT NULL,
  offered_fulfilment_date DATE NOT NULL,
  response_expires_at TIMESTAMPTZ NOT NULL,
  status TEXT NOT NULL DEFAULT 'sent'
    CHECK (status IN ('sent', 'accepted_allocated', 'accepted_lost_race', 'rejected', 'expired', 'awaiting_customer_approval')),
  responded_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_replacement_offers_group ON public.replacement_offers(group_id, status);

-- -----------------------------------------------------------------------------
-- 6. Batch Recalls & Quarantine (Â§5)
-- -----------------------------------------------------------------------------
CREATE TABLE public.product_recalls (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recall_code TEXT NOT NULL UNIQUE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE RESTRICT,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  severity TEXT NOT NULL CHECK (severity IN ('low', 'medium', 'high', 'critical_safety')),
  reason TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'quarantined', 'notifying_customers', 'resolving', 'closed')),
  initiated_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  closed_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.recall_affected_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  recall_id UUID NOT NULL REFERENCES public.product_recalls(id) ON DELETE CASCADE,
  order_id UUID REFERENCES public.orders(id) ON DELETE SET NULL,
  hub_inventory_id UUID REFERENCES public.hub_inventory(id) ON DELETE SET NULL,
  customer_notified_at TIMESTAMPTZ,
  resolution_type TEXT CHECK (resolution_type IN ('refund', 'replacement', 'destroyed_stock', 'cleared')),
  resolution_notes TEXT,
  resolved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- -----------------------------------------------------------------------------
-- 7. PLAZ Knowledge & Guidance Centre (Â§13)
-- -----------------------------------------------------------------------------
CREATE TABLE public.knowledge_articles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  slug TEXT NOT NULL UNIQUE,
  title TEXT NOT NULL,
  summary TEXT,
  body_markdown TEXT NOT NULL,
  content_type TEXT NOT NULL DEFAULT 'article' CHECK (content_type IN ('article', 'faq', 'video', 'pdf', 'checklist', 'sop')),
  audience_roles public.plaz_role[] NOT NULL DEFAULT '{customer}',
  is_confidential_internal BOOLEAN NOT NULL DEFAULT FALSE,
  category_slug TEXT,
  language TEXT NOT NULL DEFAULT 'en',
  version INTEGER NOT NULL DEFAULT 1,
  requires_acknowledgement BOOLEAN NOT NULL DEFAULT FALSE,
  owner_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'draft' CHECK (status IN ('draft', 'under_review', 'published', 'archived')),
  effective_from TIMESTAMPTZ,
  review_due_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.knowledge_acknowledgements (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  article_id UUID NOT NULL REFERENCES public.knowledge_articles(id) ON DELETE CASCADE,
  article_version INTEGER NOT NULL,
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  acknowledged_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (article_id, article_version, user_id)
);

-- -----------------------------------------------------------------------------
-- 8. Reliability, Maker-Checker, AI Advisory Logs & Background Jobs (Â§14, Â§15, Â§20)
-- -----------------------------------------------------------------------------
CREATE TABLE public.idempotency_keys (
  key TEXT PRIMARY KEY,
  scope TEXT NOT NULL,
  actor_user_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  response_json JSONB,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL
);

CREATE TABLE public.maker_checker_approvals (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  action_type TEXT NOT NULL, -- 'settlement_payout', 'large_refund', 'tag_revoke', 'capacity_override'
  entity_table TEXT NOT NULL,
  entity_id TEXT NOT NULL,
  payload_json JSONB NOT NULL,
  requested_by UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
  reason TEXT,
  decided_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (approved_by IS NULL OR approved_by <> requested_by)
);

CREATE TABLE public.ai_decision_logs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  task_type TEXT NOT NULL, -- 'doc_extraction', 'claim_flag', 'support_summary', 'kgc_answer'
  entity_table TEXT,
  entity_id TEXT,
  model_name TEXT,
  output_json JSONB NOT NULL,
  source_refs JSONB NOT NULL DEFAULT '[]'::jsonb,
  human_override_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  human_override_decision TEXT,
  human_override_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.background_jobs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  job_type TEXT NOT NULL,
  payload_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  status TEXT NOT NULL DEFAULT 'queued' CHECK (status IN ('queued', 'running', 'succeeded', 'failed', 'dead_letter')),
  attempts INTEGER NOT NULL DEFAULT 0,
  max_attempts INTEGER NOT NULL DEFAULT 3,
  last_error TEXT,
  scheduled_for TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  started_at TIMESTAMPTZ,
  finished_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);


-- >>>>>>>>>>>>>>>>>>>> 00012_master_brief_rls_and_seed.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00012: RLS, Atomic Capacity Reservation RPC & Brief Seeds
-- =============================================================================

-- Enable RLS on all new tables
ALTER TABLE public.seller_agreements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tag_definitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tag_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_active_tags ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_tag_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.offer_recurring_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_product_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.offer_pack_variants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.offer_capacity_reservations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.offer_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_fulfilment_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_acceptance_reminders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.replacement_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_recalls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recall_affected_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.knowledge_articles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.knowledge_acknowledgements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.idempotency_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maker_checker_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_decision_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.background_jobs ENABLE ROW LEVEL SECURITY;

-- Immutable tag event log
CREATE TRIGGER trg_product_tag_events_immutable
  BEFORE UPDATE OR DELETE ON public.product_tag_events
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_immutable_mutation();

-- RLS Policies
CREATE POLICY seller_agreements_own_or_admin ON public.seller_agreements
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY seller_agreements_insert ON public.seller_agreements
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY tag_defs_read ON public.product_tag_definitions
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY tag_defs_admin ON public.product_tag_definitions
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

CREATE POLICY tag_apps_own_or_reviewer ON public.product_tag_applications
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY tag_apps_seller_insert ON public.product_tag_applications
  FOR INSERT WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY tag_apps_reviewer_update ON public.product_tag_applications
  FOR UPDATE USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );

CREATE POLICY active_tags_public_read ON public.product_active_tags
  FOR SELECT USING (is_active = TRUE OR public.is_admin());
CREATE POLICY active_tags_reviewer_write ON public.product_active_tags
  FOR ALL USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );

CREATE POLICY tag_events_read ON public.product_tag_events
  FOR SELECT USING (public.is_admin() OR EXISTS (
    SELECT 1 FROM public.products p WHERE p.id = product_id AND p.seller_id = public.current_seller_id()
  ));

CREATE POLICY recurring_schedules_own_or_admin ON public.offer_recurring_schedules
  FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY offers_public_read_open ON public.seller_product_offers
  FOR SELECT USING (
    status IN ('open', 'sold_out', 'scheduled')
    OR seller_id = public.current_seller_id()
    OR public.is_admin()
  );
CREATE POLICY offers_seller_write ON public.seller_product_offers
  FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (TRUE);
CREATE POLICY offer_variants_manage ON public.offer_pack_variants
  FOR ALL USING (EXISTS (
    SELECT 1 FROM public.seller_product_offers o
    WHERE o.id = offer_id AND (o.seller_id = public.current_seller_id() OR public.is_admin())
  ));

CREATE POLICY reservations_read ON public.offer_capacity_reservations
  FOR SELECT USING (
    customer_id = public.current_customer_id()
    OR public.is_admin()
    OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id())
  );

CREATE POLICY offer_events_read ON public.offer_events
  FOR SELECT USING (
    public.is_admin()
    OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id())
  );

CREATE POLICY fulfilment_groups_read ON public.order_fulfilment_groups
  FOR SELECT USING (
    seller_id = public.current_seller_id()
    OR original_seller_id = public.current_seller_id()
    OR public.customer_owns_order(order_id)
    OR public.is_admin()
  );
CREATE POLICY fulfilment_groups_admin_write ON public.order_fulfilment_groups
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

CREATE POLICY reminders_read ON public.seller_acceptance_reminders
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY replacement_offers_read ON public.replacement_offers
  FOR SELECT USING (candidate_seller_id = public.current_seller_id() OR public.is_admin());

CREATE POLICY recalls_admin_or_seller_read ON public.product_recalls
  FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
CREATE POLICY recalls_admin_write ON public.product_recalls
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));

CREATE POLICY recall_items_admin ON public.recall_affected_items
  FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

-- Knowledge & Guidance Centre: separate public articles from confidential internal SOPs!
CREATE POLICY knowledge_read ON public.knowledge_articles
  FOR SELECT USING (
    public.is_admin()
    OR (status = 'published' AND is_confidential_internal = FALSE)
  );
CREATE POLICY knowledge_admin_write ON public.knowledge_articles
  FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin'))
  WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

CREATE POLICY knowledge_ack_own ON public.knowledge_acknowledgements
  FOR ALL USING (user_id = auth.uid() OR public.is_admin())
  WITH CHECK (user_id = auth.uid() OR public.is_admin());

CREATE POLICY idempotency_admin_only ON public.idempotency_keys
  FOR ALL USING (public.is_admin());
CREATE POLICY maker_checker_admin_only ON public.maker_checker_approvals
  FOR ALL USING (public.is_admin());
CREATE POLICY ai_logs_admin_only ON public.ai_decision_logs
  FOR ALL USING (public.is_admin());
CREATE POLICY background_jobs_admin_only ON public.background_jobs
  FOR ALL USING (public.is_admin());

-- -----------------------------------------------------------------------------
-- Atomic Capacity Reservation RPC (Prevents concurrent overselling â€” Â§6, Â§20)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reserve_offer_capacity(
  p_offer_id UUID,
  p_variant_id UUID,
  p_units INTEGER,
  p_idempotency_key TEXT,
  p_ttl_minutes INTEGER DEFAULT 15
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_existing public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_variant public.offer_pack_variants%ROWTYPE;
  v_needed_base NUMERIC(12, 3);
  v_remaining NUMERIC(12, 3);
  v_res_id UUID;
BEGIN
  IF p_units <= 0 THEN
    RAISE EXCEPTION 'Units requested must be greater than zero.';
  END IF;

  -- Idempotency check
  SELECT * INTO v_existing FROM public.offer_capacity_reservations WHERE idempotency_key = p_idempotency_key;
  IF FOUND THEN
    RETURN jsonb_build_object('idempotent', TRUE, 'reservation_id', v_existing.id, 'status', v_existing.status);
  END IF;

  -- Lock the offer row strictly to serialize concurrent checkouts
  SELECT * INTO v_offer FROM public.seller_product_offers WHERE id = p_offer_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer not found.';
  END IF;

  IF v_offer.status <> 'open' THEN
    RAISE EXCEPTION 'Offer is not open for pre-orders (status: %).', v_offer.status;
  END IF;

  IF NOW() >= v_offer.customer_order_deadline THEN
    UPDATE public.seller_product_offers SET status = 'closed_deadline' WHERE id = p_offer_id;
    RAISE EXCEPTION 'Customer order deadline has passed for this offer.';
  END IF;

  SELECT * INTO v_variant FROM public.offer_pack_variants WHERE id = p_variant_id AND offer_id = p_offer_id AND is_active = TRUE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pack variant not found or inactive for this offer.';
  END IF;

  IF p_units < v_variant.min_order_qty OR p_units > v_variant.max_order_qty THEN
    RAISE EXCEPTION 'Quantity must be between % and %.', v_variant.min_order_qty, v_variant.max_order_qty;
  END IF;

  v_needed_base := v_variant.pack_size_base * p_units;
  v_remaining := v_offer.total_capacity_base - v_offer.reserved_capacity_base - v_offer.confirmed_capacity_base;

  IF v_needed_base > v_remaining THEN
    IF v_remaining <= 0 THEN
      UPDATE public.seller_product_offers SET status = 'sold_out' WHERE id = p_offer_id;
    END IF;
    RAISE EXCEPTION 'Insufficient capacity. Remaining: % %, requested: % %.',
      v_remaining, v_offer.base_unit, v_needed_base, v_offer.base_unit;
  END IF;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base + v_needed_base,
         status = CASE WHEN (reserved_capacity_base + v_needed_base + confirmed_capacity_base) >= total_capacity_base THEN 'sold_out' ELSE status END
   WHERE id = p_offer_id;

  INSERT INTO public.offer_capacity_reservations (
    offer_id, variant_id, customer_id, idempotency_key, units_requested,
    capacity_base_reserved, status, expires_at
  )
  VALUES (
    p_offer_id, p_variant_id, public.current_customer_id(), p_idempotency_key, p_units,
    v_needed_base, 'reserved', NOW() + make_interval(mins => p_ttl_minutes)
  )
  RETURNING id INTO v_res_id;

  RETURN jsonb_build_object(
    'idempotent', FALSE,
    'reservation_id', v_res_id,
    'reserved_base', v_needed_base,
    'base_unit', v_offer.base_unit
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- Working Baseline Reference Seeds (Â§4, Â§11)
-- -----------------------------------------------------------------------------
INSERT INTO public.product_tag_definitions (
  tag_tier, display_name, scope_explanation, requires_independent_evidence, validity_days
)
VALUES
  (
    'base',
    'Base',
    'Product meets PLAZ baseline listing, seller verification, and applicable regulatory/labelling checks. Not a government endorsement.',
    TRUE, 365
  ),
  (
    'gold',
    'Gold',
    'Product has enhanced verified inspection, hygiene/process documentation, and supporting quality/lab evidence beyond baseline. Not a government endorsement.',
    TRUE, 180
  ),
  (
    'organic',
    'Organic',
    'Separate substantiated claim backed by valid applicable organic certification or legally acceptable evidence. Not automatically a higher score than Gold.',
    TRUE, 180
  )
ON CONFLICT (tag_tier) DO NOTHING;

-- Indicative launch commission baselines live in supabase/seed/seed.sql
-- so they run after product_categories are populated on fresh databases.

-- Commercial baseline settings (Â§7, Â§11)
INSERT INTO public.system_settings (key, value_json, description, is_public)
VALUES
  ('commercial.seller_registration_fee_inr', '0'::jsonb, 'Working baseline: zero seller registration fee.', TRUE),
  ('commercial.seller_monthly_fee_inr', '0'::jsonb, 'Working baseline: zero mandatory seller monthly fee.', TRUE),
  ('commercial.customer_platform_fee_inr', '0'::jsonb, 'Working baseline: zero customer platform fee initially.', TRUE),
  ('commercial.delivery_charge_commissionable', 'false'::jsonb, 'Delivery charges are not commissionable unless separately approved.', FALSE),
  ('recovery.target_window_minutes', '10'::jsonb, 'Target window (5-10 min) to resolve or escalate seller acceptance failure.', FALSE),
  ('recovery.parallel_offer_window_minutes', '3'::jsonb, 'Short response window for parallel replacement seller requests.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Baseline public Knowledge & Guidance Centre articles (Â§13)
INSERT INTO public.knowledge_articles (slug, title, summary, body_markdown, content_type, audience_roles, is_confidential_internal, status, effective_from)
VALUES
  (
    'understanding-base-gold-organic-tags',
    'Understanding Base, Gold & Organic Product Tags',
    'Product-specific verification tags explained clearly â€” no implied government endorsement.',
    'Base, Gold, and Organic are **product-specific tags**, never seller-wide badges. Organic is a separately substantiated claim backed by valid organic certification or legally acceptable evidence â€” it is not automatically a higher quality score than Gold.',
    'article',
    ARRAY['customer', 'seller']::public.plaz_role[],
    FALSE,
    'published',
    NOW()
  ),
  (
    'how-dated-pre-orders-and-replacement-work',
    'How Dated Pre-Orders & Equivalent Replacement Work',
    'Order-by deadlines vs delivery dates, capacity reservations, and explicit checkout consent.',
    'Each fulfilment date is a separate offer with its own deadline and capacity. At checkout, you may explicitly opt in to equivalent-seller replacement. PLAZ never silently downgrades a product tag or changes price, pack size, or fulfilment date without your approval.',
    'faq',
    ARRAY['customer']::public.plaz_role[],
    FALSE,
    'published',
    NOW()
  ),
  (
    'sop-rapid-recovery-5-10-min',
    'SOP: 5â€“10 Minute Acceptance Recovery Protocol',
    'Internal operations playbook for overdue or rejected fulfilment groups.',
    '0â€“1 min: Alert Admin Ops. 1â€“3 min: Rank strictly equivalent candidate sellers. 3â€“5 min: Parallel replacement offers. 5â€“7 min: Validate acceptance & atomic capacity. 7â€“10 min: Notify customer or escalate for refund/proposal.',
    'sop',
    ARRAY['super_admin', 'admin', 'ops_manager']::public.plaz_role[],
    TRUE,
    'published',
    NOW()
  )
ON CONFLICT (slug) DO NOTHING;


-- >>>>>>>>>>>>>>>>>>>> 00013_final_security_fixes.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00013: Final Security & Concurrency Hardening (Additive)
-- Fixes:
--   1. reserve_offer_capacity: auth check, customer check, TTL bounds (1..30m),
--      idempotency isolation (no cross-user leak), reject expired retries.
--   2. release_expired_offer_reservations() with FOR UPDATE SKIP LOCKED
--      (prevents double decrementing reservations).
--   3. confirm_offer_reservation() (service-role / admin only, rejects expired).
--   4. Column-level guards on sellers, products, and seller_product_offers
--      (blocks seller tampering with lifecycle_status, reliability_score,
--       reserved_capacity_base, confirmed_capacity_base, cancelled_capacity_base).
--   5. Restrict offer_variants_read (no public leak of draft/cancelled/suspended).
--   6. Missing updated_at & audit triggers on 00011 tables.
--   7. Explicit REVOKE/GRANT EXECUTE across all public functions.
-- Safe & repeatable (CREATE OR REPLACE / DROP IF EXISTS â€” zero data loss).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Hardened reserve_offer_capacity (Auth, Ownership, TTL, Idempotency)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reserve_offer_capacity(
  p_offer_id UUID,
  p_variant_id UUID,
  p_units INTEGER,
  p_idempotency_key TEXT,
  p_ttl_minutes INTEGER DEFAULT 15
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_customer_id UUID;
  v_clean_key TEXT;
  v_existing public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_variant public.offer_pack_variants%ROWTYPE;
  v_needed_base NUMERIC(12, 3);
  v_remaining NUMERIC(12, 3);
  v_res_id UUID;
BEGIN
  -- Require authenticated caller with a valid customer profile
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required to reserve offer capacity.';
  END IF;

  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Valid customer profile required to reserve offer capacity.';
  END IF;

  v_clean_key := trim(COALESCE(p_idempotency_key, ''));
  IF length(v_clean_key) < 8 THEN
    RAISE EXCEPTION 'Idempotency key must be at least 8 characters.';
  END IF;

  IF p_units IS NULL OR p_units <= 0 THEN
    RAISE EXCEPTION 'Units requested must be greater than zero.';
  END IF;

  IF p_ttl_minutes IS NULL OR p_ttl_minutes < 1 OR p_ttl_minutes > 30 THEN
    RAISE EXCEPTION 'Reservation TTL must be between 1 and 30 minutes.';
  END IF;

  -- Scoped idempotency lookup (never leak another customer's reservation)
  SELECT * INTO v_existing
    FROM public.offer_capacity_reservations
   WHERE idempotency_key = v_clean_key;

  IF FOUND THEN
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    IF v_existing.status IN ('expired', 'released') OR (v_existing.status = 'reserved' AND v_existing.expires_at <= NOW()) THEN
      RAISE EXCEPTION 'Reservation has expired or been released; please start a new checkout.';
    END IF;
    RETURN jsonb_build_object(
      'idempotent', TRUE,
      'reservation_id', v_existing.id,
      'status', v_existing.status,
      'expires_at', v_existing.expires_at
    );
  END IF;

  -- Serialize concurrent checkouts on the same dated offer row
  SELECT * INTO v_offer
    FROM public.seller_product_offers
   WHERE id = p_offer_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer not found.';
  END IF;

  IF v_offer.status <> 'open' THEN
    RAISE EXCEPTION 'Offer is not open for pre-orders (status: %).', v_offer.status;
  END IF;

  IF NOW() >= v_offer.customer_order_deadline THEN
    UPDATE public.seller_product_offers SET status = 'closed_deadline' WHERE id = p_offer_id;
    RAISE EXCEPTION 'Customer order deadline has passed for this offer.';
  END IF;

  SELECT * INTO v_variant
    FROM public.offer_pack_variants
   WHERE id = p_variant_id
     AND offer_id = p_offer_id
     AND is_active = TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pack variant not found or inactive for this offer.';
  END IF;

  IF p_units < v_variant.min_order_qty OR p_units > v_variant.max_order_qty THEN
    RAISE EXCEPTION 'Quantity must be between % and %.', v_variant.min_order_qty, v_variant.max_order_qty;
  END IF;

  v_needed_base := round(v_variant.pack_size_base * p_units, 3);
  v_remaining := v_offer.total_capacity_base - v_offer.reserved_capacity_base - v_offer.confirmed_capacity_base;

  IF v_needed_base > v_remaining THEN
    IF v_remaining <= 0 THEN
      UPDATE public.seller_product_offers SET status = 'sold_out' WHERE id = p_offer_id;
    END IF;
    RAISE EXCEPTION 'Insufficient capacity. Remaining: % %, requested: % %.',
      v_remaining, v_offer.base_unit, v_needed_base, v_offer.base_unit;
  END IF;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base + v_needed_base,
         status = CASE
           WHEN (reserved_capacity_base + v_needed_base + confirmed_capacity_base) >= total_capacity_base
           THEN 'sold_out'
           ELSE status
         END
   WHERE id = p_offer_id;

  INSERT INTO public.offer_capacity_reservations (
    offer_id, variant_id, customer_id, idempotency_key, units_requested,
    capacity_base_reserved, status, expires_at
  )
  VALUES (
    p_offer_id, p_variant_id, v_customer_id, v_clean_key, p_units,
    v_needed_base, 'reserved', NOW() + make_interval(mins => p_ttl_minutes)
  )
  RETURNING id INTO v_res_id;

  RETURN jsonb_build_object(
    'idempotent', FALSE,
    'reservation_id', v_res_id,
    'reserved_base', v_needed_base,
    'base_unit', v_offer.base_unit,
    'expires_at', NOW() + make_interval(mins => p_ttl_minutes)
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Double-Release-Proof Expired Reservation Sweeper
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.release_expired_offer_reservations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_res RECORD;
  v_released_count INTEGER := 0;
BEGIN
  FOR v_res IN
    SELECT id, offer_id, capacity_base_reserved
      FROM public.offer_capacity_reservations
     WHERE status = 'reserved'
       AND expires_at <= NOW()
       FOR UPDATE SKIP LOCKED
  LOOP
    -- Atomic state transition ensures a reservation can NEVER be decremented twice
    UPDATE public.offer_capacity_reservations
       SET status = 'expired',
           released_reason = 'ttl_expired'
     WHERE id = v_res.id
       AND status = 'reserved';

    IF FOUND THEN
      UPDATE public.seller_product_offers
         SET reserved_capacity_base = GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved),
             status = CASE
               WHEN status = 'sold_out'
                    AND NOW() < customer_order_deadline
                    AND (total_capacity_base - GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved) - confirmed_capacity_base) > 0
               THEN 'open'
               ELSE status
             END
       WHERE id = v_res.offer_id;

      v_released_count := v_released_count + 1;
    END IF;
  END LOOP;

  RETURN v_released_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Confirm Reservation Atomically (Rejects Expired Reservations)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_offer_reservation(
  p_reservation_id UUID,
  p_order_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_res public.offer_capacity_reservations%ROWTYPE;
BEGIN
  -- Strictly server-side (service_role) or admin caller
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only server-side payment verification or admins may confirm reservations.';
  END IF;

  SELECT * INTO v_res
    FROM public.offer_capacity_reservations
   WHERE id = p_reservation_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation not found.';
  END IF;

  IF v_res.status = 'confirmed' THEN
    RETURN jsonb_build_object('idempotent', TRUE, 'status', 'confirmed');
  END IF;

  IF v_res.status <> 'reserved' OR v_res.expires_at <= NOW() THEN
    -- Mark exception so ops triggers refund/replacement instead of silent oversell
    UPDATE public.offer_capacity_reservations
       SET status = 'exception_oversold',
           order_id = p_order_id,
           released_reason = 'late_payment_after_expiry'
     WHERE id = p_reservation_id AND status = 'reserved';
    RAISE EXCEPTION 'Reservation expired or invalid; route payment to exception/refund workflow.';
  END IF;

  UPDATE public.offer_capacity_reservations
     SET status = 'confirmed',
         order_id = p_order_id
   WHERE id = p_reservation_id;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved),
         confirmed_capacity_base = confirmed_capacity_base + v_res.capacity_base_reserved
   WHERE id = v_res.offer_id;

  RETURN jsonb_build_object('idempotent', FALSE, 'status', 'confirmed', 'reservation_id', p_reservation_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Strengthen Column-Level Guards on sellers, products & seller_product_offers
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_seller_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.payout_verified := FALSE;
      NEW.reliability_score := 100;
      NEW.avg_acceptance_minutes := NULL;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
         OR NEW.reliability_score IS DISTINCT FROM OLD.reliability_score
         OR NEW.avg_acceptance_minutes IS DISTINCT FROM OLD.avg_acceptance_minutes
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval, lifecycle, reliability, or payout fields.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.approval_status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/admin reviewers may approve products, change lifecycle status, or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- Prevent sellers from directly tampering with reserved/confirmed/cancelled capacity counters
CREATE OR REPLACE FUNCTION public.guard_offer_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.reserved_capacity_base := 0;
      NEW.confirmed_capacity_base := 0;
      NEW.cancelled_capacity_base := 0;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.reserved_capacity_base IS DISTINCT FROM OLD.reserved_capacity_base
         OR NEW.confirmed_capacity_base IS DISTINCT FROM OLD.confirmed_capacity_base
         OR NEW.cancelled_capacity_base IS DISTINCT FROM OLD.cancelled_capacity_base THEN
        RAISE EXCEPTION 'Reserved, confirmed, and cancelled capacity counters are system-managed and cannot be modified directly.';
      END IF;
      IF NEW.total_capacity_base < (OLD.reserved_capacity_base + OLD.confirmed_capacity_base) THEN
        RAISE EXCEPTION 'Total capacity cannot be reduced below committed (reserved + confirmed) quantity.';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base THEN
    INSERT INTO public.offer_events (offer_id, actor_user_id, event_type, before_json, after_json)
    VALUES (
      NEW.id,
      auth.uid(),
      'capacity_changed',
      jsonb_build_object('total_capacity_base', OLD.total_capacity_base),
      jsonb_build_object('total_capacity_base', NEW.total_capacity_base)
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_offers_guard_privileged ON public.seller_product_offers;
CREATE TRIGGER trg_offers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.seller_product_offers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_offer_privileged_columns();

-- -----------------------------------------------------------------------------
-- 5. Restrict offer_variants_read (No Public Leak of Unpublished/Cancelled Offers)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.seller_product_offers o
      WHERE o.id = offer_id
        AND (
          o.status IN ('open', 'sold_out', 'scheduled')
          OR o.seller_id = public.current_seller_id()
          OR public.is_admin()
        )
    )
  );

-- -----------------------------------------------------------------------------
-- 6. Missing updated_at & Audit Triggers on 00011 Mutable/Sensitive Tables
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'product_tag_applications',
    'offer_recurring_schedules',
    'seller_product_offers',
    'offer_capacity_reservations',
    'order_fulfilment_groups',
    'product_recalls',
    'knowledge_articles'
  ]
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_updated_at ON public.%I;', tbl, tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'product_active_tags',
    'seller_product_offers',
    'product_recalls',
    'maker_checker_approvals'
  ]
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_audit ON public.%I;', tbl, tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_%I_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Explicit REVOKE / GRANT EXECUTE Permissions on Public Functions
-- -----------------------------------------------------------------------------
-- Trigger & internal functions: block direct RPC execution by PUBLIC / anon / authenticated
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prevent_immutable_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_admin_audit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_document_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_customer_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_wallet_setting() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_awarded_badge_evidence() FROM PUBLIC, anon, authenticated;

-- Privileged capacity RPCs
REVOKE ALL ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.release_expired_offer_reservations() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_offer_reservations() TO service_role;

REVOKE ALL ON FUNCTION public.confirm_offer_reservation(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_offer_reservation(UUID, UUID) TO authenticated, service_role;

-- Read-only STABLE RLS helper functions must remain callable for RLS policy evaluation
GRANT EXECUTE ON FUNCTION public.has_role(public.plaz_role) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_seller_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_customer_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_delivery_partner_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.seller_has_order(UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.customer_owns_order(UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.partner_assigned_to_shipment(UUID) TO anon, authenticated, service_role;


-- >>>>>>>>>>>>>>>>>>>> 00014_notification_update_guard.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Migration 00014: Notification Update Column Guard (Narrowly Scoped)
--
-- Security behaviour:
--   - Applies ONLY on BEFORE UPDATE (does not affect INSERT or SELECT).
--   - Non-admin authenticated users may update ONLY `read_at` on their own
--     notifications (row ownership enforced by RLS policy `notifications_mark_read`).
--   - Blocks non-admin edits to: id, user_id, channel, title, body, data_json,
--     sent_at, and created_at.
--   - Preserves legitimate admin (`public.is_admin()`) and server-side
--     (`service_role`, where `auth.uid() IS NULL`) operations.
--
-- Intentionally deferred (documented future prerequisites):
--   1. Phone-only SMS OTP signup: requires making `public.users.email` nullable
--      with CHECK (email IS NOT NULL OR phone IS NOT NULL) before enabling
--      email-less phone auth in Supabase Auth.
--   2. Financial ledger balanced double-entry enforcement: mandatory prerequisite
--      before live payment settlements â€” add `journal_batch_id UUID` + deferred
--      constraint trigger verifying SUM(debits) = SUM(credits) per batch, and
--      update payment/refund Edge Functions to emit offsetting pairs.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.guard_notification_update_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.channel IS DISTINCT FROM OLD.channel
       OR NEW.title IS DISTINCT FROM OLD.title
       OR NEW.body IS DISTINCT FROM OLD.body
       OR NEW.data_json IS DISTINCT FROM OLD.data_json
       OR NEW.sent_at IS DISTINCT FROM OLD.sent_at
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Users may only update read_at on their own notifications.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_notifications_guard_update ON public.notifications;
CREATE TRIGGER trg_notifications_guard_update
  BEFORE UPDATE ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_notification_update_columns();

REVOKE ALL ON FUNCTION public.guard_notification_update_columns() FROM PUBLIC, anon, authenticated;


-- >>>>>>>>>>>>>>>>>>>> seed/seed.sql <<<<<<<<<<<<<<<<<<<<

-- =============================================================================
-- PLAZ Reference Seed Data (Non-Fake Configuration & Master Catalog Data)
-- Contains ONLY structural reference records: categories, badge definitions,
-- and initial configurable template rules (adjust via Admin Portal).
-- =============================================================================

-- Initial 4 core marketplace categories (extensible for clothing, household, toys, etc.)
INSERT INTO public.product_categories (name, slug, description, requires_cold_chain, requires_fssai, sort_order)
VALUES
  ('Snacks', 'snacks', 'Locally produced savory and sweet snacks with batch traceability.', FALSE, TRUE, 1),
  ('Dairy', 'dairy', 'Fresh milk, curd, ghee, paneer, and artisanal dairy requiring cold-chain handling.', TRUE, TRUE, 2),
  ('Meat', 'meat', 'Hygienically processed meat and poultry with strict cold-chain and FSSAI compliance.', TRUE, TRUE, 3),
  ('Fruits and Vegetables', 'fruits-and-vegetables', 'Farm-sourced fresh produce with origin traceability and optional residue testing.', TRUE, FALSE, 4)
ON CONFLICT (slug) DO NOTHING;

-- Verification badge definitions (awarded strictly after evidence approval)
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection, validity_days
)
VALUES
  (
    'PLAZ_FSSAI_VERIFIED',
    'FSSAI Verified',
    'fssai_regulatory',
    'Seller regulatory/FSSAI documentation has been checked and approved by PLAZ compliance staff.',
    'shield-check',
    TRUE, FALSE, FALSE, 365
  ),
  (
    'PLAZ_LAB_VERIFIED',
    'Lab Evidence Verified',
    'lab_testing',
    'Backed by an approved accredited laboratory report covering defined safety/quality parameters.',
    'flask-conical',
    TRUE, TRUE, FALSE, 180
  ),
  (
    'PLAZ_HYGIENE_VERIFIED',
    'Hygiene & Process Verified',
    'plaz_hygiene_process',
    'Facility and handling processes passed PLAZ hygiene inspection checklist.',
    'sparkles',
    TRUE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_TRACEABLE_ORIGIN',
    'Supplier Traceability Verified',
    'supplier_traceability',
    'Source farm, processor, or supplier lineage has been documented and verified.',
    'map-pin-check',
    FALSE, FALSE, TRUE, 180
  )
ON CONFLICT (code) DO NOTHING;

-- Initial subscription plan templates (free and paid tiers; editable by Admin)
INSERT INTO public.subscription_plans (code, name, audience, billing_interval, price_inr, benefits_json)
VALUES
  ('CUST_FREE', 'Customer Standard', 'customer', 'monthly', 0, '{"priority_slots": false}'::jsonb),
  ('SELLER_STARTER', 'Seller Starter', 'seller', 'monthly', 0, '{"max_active_products": 25}'::jsonb)
ON CONFLICT (code) DO NOTHING;

-- Initial baseline system settings (non-secret operational defaults)
INSERT INTO public.system_settings (key, value_json, description, is_public)
VALUES
  ('marketplace.wallet_enabled', 'false'::jsonb, 'Stored-value customer wallet disabled pending regulatory compliance review.', TRUE),
  ('verification.expiry_warning_days', '[30, 14, 7]'::jsonb, 'Days prior to document/lab report expiry to emit reminders.', FALSE),
  ('logistics.default_volumetric_divisor', '5000'::jsonb, 'Default cm3/kg volumetric weight divisor.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Indicative launch commission baseline (Master Brief Â§11 â€” Admin configurable)
INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Fruits & Vegetables (4%)', id, 'percentage', 4, TRUE
FROM public.product_categories WHERE slug = 'fruits-and-vegetables'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Fruits & Vegetables (4%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Dairy (5%)', id, 'percentage', 5, TRUE
FROM public.product_categories WHERE slug = 'dairy'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Dairy (5%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Meat (6%)', id, 'percentage', 6, TRUE
FROM public.product_categories WHERE slug = 'meat'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Meat (6%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Snacks (8%)', id, 'percentage', 8, TRUE
FROM public.product_categories WHERE slug = 'snacks'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Snacks (8%)');


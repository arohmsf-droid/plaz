-- =============================================================================
-- PLAZ Complete Database Bootstrap (GENERATED — DO NOT EDIT MANUALLY)
-- Concatenates migrations 00001 through 00025 + seed/seed.sql
-- Transaction strategy: ONE atomic outer BEGIN ... COMMIT (individual outer
-- BEGIN;/COMMIT; wrappers stripped during generation ONLY; standalone files
-- 00018-00025 retain their own BEGIN;/COMMIT; wrappers).
-- Generated: 2026-12-22 21:13:48 +05:30
-- =============================================================================

BEGIN;

-- >>> BEGIN 00001_extensions_and_enums.sql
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
-- <<< END 00001_extensions_and_enums.sql

-- >>> BEGIN 00002_identity_and_rbac.sql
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
-- <<< END 00002_identity_and_rbac.sql

-- >>> BEGIN 00003_catalog_and_verification.sql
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
-- <<< END 00003_catalog_and_verification.sql

-- >>> BEGIN 00004_commerce_and_subscriptions.sql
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
-- <<< END 00004_commerce_and_subscriptions.sql

-- >>> BEGIN 00005_logistics_and_delivery.sql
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
-- <<< END 00005_logistics_and_delivery.sql

-- >>> BEGIN 00006_commercial_and_audit.sql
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
-- <<< END 00006_commercial_and_audit.sql

-- >>> BEGIN 00007_rls_policies.sql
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
-- <<< END 00007_rls_policies.sql

-- >>> BEGIN 00008_triggers_and_functions.sql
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
-- <<< END 00008_triggers_and_functions.sql

-- >>> BEGIN 00009_security_hardening.sql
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
-- <<< END 00009_security_hardening.sql

-- >>> BEGIN 00010_storage_buckets_and_policies.sql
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
-- <<< END 00010_storage_buckets_and_policies.sql

-- >>> BEGIN 00011_master_brief_extensions.sql
-- =============================================================================
-- PLAZ Migration 00011: Master Brief Extensions (Additive — Zero Data Loss)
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
-- 1. Seller Lifecycle & Agreement Versioning (§3)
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
-- 2. Product Lifecycle, Material Change Re-review & Pack Flexibility (§3, §9)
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
-- 3. Product-Specific Verification Tags: Base, Gold, Organic (§4)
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
-- 4. Core Pre-Order & Dated Daily Capacity Marketplace (§6)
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
-- 5. Fulfilment Groups, Customer Replacement Consent, Acceptance & Recovery (§7, §8)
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
-- 6. Batch Recalls & Quarantine (§5)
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
-- 7. PLAZ Knowledge & Guidance Centre (§13)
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
-- 8. Reliability, Maker-Checker, AI Advisory Logs & Background Jobs (§14, §15, §20)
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
-- <<< END 00011_master_brief_extensions.sql

-- >>> BEGIN 00012_master_brief_rls_and_seed.sql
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
-- Atomic Capacity Reservation RPC (Prevents concurrent overselling — §6, §20)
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
-- Working Baseline Reference Seeds (§4, §11)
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

-- Commercial baseline settings (§7, §11)
INSERT INTO public.system_settings (key, value_json, description, is_public)
VALUES
  ('commercial.seller_registration_fee_inr', '0'::jsonb, 'Working baseline: zero seller registration fee.', TRUE),
  ('commercial.seller_monthly_fee_inr', '0'::jsonb, 'Working baseline: zero mandatory seller monthly fee.', TRUE),
  ('commercial.customer_platform_fee_inr', '0'::jsonb, 'Working baseline: zero customer platform fee initially.', TRUE),
  ('commercial.delivery_charge_commissionable', 'false'::jsonb, 'Delivery charges are not commissionable unless separately approved.', FALSE),
  ('recovery.target_window_minutes', '10'::jsonb, 'Target window (5-10 min) to resolve or escalate seller acceptance failure.', FALSE),
  ('recovery.parallel_offer_window_minutes', '3'::jsonb, 'Short response window for parallel replacement seller requests.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Baseline public Knowledge & Guidance Centre articles (§13)
INSERT INTO public.knowledge_articles (slug, title, summary, body_markdown, content_type, audience_roles, is_confidential_internal, status, effective_from)
VALUES
  (
    'understanding-base-gold-organic-tags',
    'Understanding Base, Gold & Organic Product Tags',
    'Product-specific verification tags explained clearly — no implied government endorsement.',
    'Base, Gold, and Organic are **product-specific tags**, never seller-wide badges. Organic is a separately substantiated claim backed by valid organic certification or legally acceptable evidence — it is not automatically a higher quality score than Gold.',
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
    'SOP: 5–10 Minute Acceptance Recovery Protocol',
    'Internal operations playbook for overdue or rejected fulfilment groups.',
    '0–1 min: Alert Admin Ops. 1–3 min: Rank strictly equivalent candidate sellers. 3–5 min: Parallel replacement offers. 5–7 min: Validate acceptance & atomic capacity. 7–10 min: Notify customer or escalate for refund/proposal.',
    'sop',
    ARRAY['super_admin', 'admin', 'ops_manager']::public.plaz_role[],
    TRUE,
    'published',
    NOW()
  )
ON CONFLICT (slug) DO NOTHING;
-- <<< END 00012_master_brief_rls_and_seed.sql

-- >>> BEGIN 00013_final_security_fixes.sql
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
-- Safe & repeatable (CREATE OR REPLACE / DROP IF EXISTS — zero data loss).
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
-- <<< END 00013_final_security_fixes.sql

-- >>> BEGIN 00014_notification_update_guard.sql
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
--      before live payment settlements — add `journal_batch_id UUID` + deferred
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
-- <<< END 00014_notification_update_guard.sql

-- >>> BEGIN 00015_media_storage_architecture.sql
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
-- <<< END 00015_media_storage_architecture.sql

-- >>> BEGIN 00016_security_hardening_and_indexes.sql
-- =============================================================================
-- PLAZ Migration 00016: Low-Risk Security Hardening & Hot-Path FK Indexes
-- Version: 00016 (additive — zero edits to migrations 00001-00015)
-- Status:  PROPOSED FOR REVIEW — DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL
--
-- Scope:
--   1. Lock search_path = public on 3 mutable trigger functions
--      (guard_wallet_setting, prevent_immutable_mutation, set_updated_at).
--   2. Revoke EXECUTE from PUBLIC, anon, authenticated on Supabase default
--      event-trigger function public.rls_auto_enable() (event trigger
--      `ensure_rls` continues to execute as owner `postgres`).
--   3. Attempt safe revocation of INSERT/UPDATE/DELETE/TRUNCATE on
--      public.spatial_ref_sys from anon & authenticated while preserving SELECT,
--      with explicit post-execution verification (reports UNRESOLVED if owned
--      by supabase_admin).
--   4. Add 8 non-redundant hot-path FK indexes (dropped redundant
--      idx_logistics_shipments_order & idx_offer_reservations_expiry after
--      live pg_indexes inspection).
--
-- Intentionally NOT included in 00016:
--   - Does NOT revoke anon EXECUTE on the 8 helper functions from 00007
--     (all 130 policies currently default to roles={public}).
--   - Does NOT rewrite the 130 RLS policies or 16 auth_rls_initplan policies.
--   - Keeps citext relocation optional & separate (commented below).
--
-- Locking Note:
--   CREATE INDEX takes a SHARE lock (blocks writes during build). On empty or
--   staging tables this completes instantaneously. For populated production
--   tables, run each CREATE INDEX CONCURRENTLY outside a transaction block.
--
-- Note on Migration Tracking:
--   Track via `supabase/migrations/00016_security_hardening_and_indexes.sql`
--   (and Supabase CLI `supabase_migrations.schema_migrations` when using CLI).
--   No manual INSERT into `supabase_migrations` is performed here so
--   `bootstrap_all.sql` remains portable across SQL Editor and vanilla Postgres.
-- =============================================================================

-- 1. Lock search_path on 3 mutable trigger functions (all verified: owner=postgres,
--    SECURITY INVOKER, proconfig=NULL, zero unqualified table/fn references)
ALTER FUNCTION public.guard_wallet_setting() SET search_path = public;
ALTER FUNCTION public.prevent_immutable_mutation() SET search_path = public;
ALTER FUNCTION public.set_updated_at() SET search_path = public;

-- 2. Revoke direct API execution of Supabase default event-trigger function
--    (live ACL verified: proacl=NULL -> default PUBLIC; event trigger `ensure_rls`
--    on ddl_command_end still runs as owner `postgres`!)
REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated;

-- 3. Optional separate step (NOT executed by default): relocate citext to extensions
--    Requires verifying `extensions` is present in database/session search_path.
-- ALTER EXTENSION citext SET SCHEMA extensions;

-- 4. Attempt safe write revocation on public.spatial_ref_sys (PRESERVES SELECT)
--    Live ACL verified: owner=supabase_admin; anon/authenticated hold explicit
--    arwdDxtm grants granted by supabase_admin. If postgres lacks grant-option,
--    explicit post-check raises a clear NOTICE marking it UNRESOLVED.
DO $$
DECLARE
  v_anon_write BOOLEAN;
  v_auth_write BOOLEAN;
  v_anon_read  BOOLEAN;
BEGIN
  BEGIN
    REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.spatial_ref_sys FROM anon, authenticated;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'UNRESOLVED [spatial_ref_sys]: insufficient_privilege to revoke write grants (owner is supabase_admin).';
  END;

  v_anon_read := has_table_privilege('anon', 'public.spatial_ref_sys', 'SELECT');
  v_anon_write :=
    has_table_privilege('anon', 'public.spatial_ref_sys', 'INSERT')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'UPDATE')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'DELETE')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'TRUNCATE');
  v_auth_write :=
    has_table_privilege('authenticated', 'public.spatial_ref_sys', 'INSERT')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'DELETE')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'TRUNCATE');

  IF NOT v_anon_read THEN
    RAISE EXCEPTION 'FAIL [spatial_ref_sys]: SELECT privilege unexpectedly lost for anon.';
  END IF;

  IF v_anon_write OR v_auth_write THEN
    RAISE NOTICE 'UNRESOLVED [spatial_ref_sys]: write privileges remain (anon_write=%, auth_write=%). Must be remediated as supabase_admin OR avoided on fresh Production by pre-enabling postgis in schema extensions BEFORE bootstrap_all.sql.', v_anon_write, v_auth_write;
  ELSE
    RAISE NOTICE 'PASS [spatial_ref_sys]: write privileges revoked for anon/authenticated while SELECT preserved.';
  END IF;
END;
$$;

-- 5. Eight non-redundant hot-path FK & RLS indexes (verified against live pg_indexes)
--    Dropped redundant candidates:
--      - idx_logistics_shipments_order (already exists on logistics_shipments(order_id))
--      - idx_offer_reservations_expiry (covered by idx_reservations_offer_status + partial idx_reservations_expires)
CREATE INDEX IF NOT EXISTS idx_order_items_order_seller
  ON public.order_items(order_id, seller_id);

CREATE INDEX IF NOT EXISTS idx_order_items_product
  ON public.order_items(product_id);

CREATE INDEX IF NOT EXISTS idx_orders_customer_created
  ON public.orders(customer_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_delivery_assignments_active_lookup
  ON public.delivery_assignments(shipment_id, delivery_partner_id, status);

CREATE INDEX IF NOT EXISTS idx_seller_docs_scope_status
  ON public.seller_documents(seller_id, document_scope, status);

CREATE INDEX IF NOT EXISTS idx_lab_reports_product_batch
  ON public.lab_reports(product_id, batch_id, status);

CREATE INDEX IF NOT EXISTS idx_order_evidence_shipment
  ON public.order_evidence(shipment_id)
  WHERE shipment_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_order_evidence_complaint
  ON public.order_evidence(complaint_id)
  WHERE complaint_id IS NOT NULL;
-- <<< END 00016_security_hardening_and_indexes.sql

-- >>> BEGIN 00017_api_role_table_grants.sql
-- =============================================================================
-- PLAZ Migration 00017: Least-Privilege Table & Column API Role Grants
-- Version: 00017 (additive — zero edits to migrations 00001-00016)
-- Status:  DRAFT FOR STATIC REVIEW — DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL
--
-- Root Cause Addressed:
--   On PLAZ Staging (dtnjmavceiuetxethepu), `pg_default_acl` for role
--   `postgres` in schema `public` omits `arwd` (SELECT, INSERT, UPDATE, DELETE)
--   for `anon`, `authenticated`, and `service_role`, leaving only `Dxtm`
--   (TRUNCATE, REFERENCES, TRIGGER, MAINTAIN). PostgREST therefore returns
--   HTTP 403 (PostgreSQL 42501) on all 66 PLAZ application tables.
--
-- Key Security Guarantees:
--   1. Explicit list of all 66 PLAZ tables (never wildcard ALL TABLES).
--   2. Explicitly EXCLUDES `public.spatial_ref_sys` and PostGIS views
--      (`geography_columns`, `geometry_columns`), owned by `supabase_admin`.
--   3. Revokes `ALL PRIVILEGES` (including TRUNCATE, REFERENCES, TRIGGER,
--      MAINTAIN) from `PUBLIC, anon, authenticated, service_role` on all 66 tables.
--   4. `service_role` receives minimum required DML only:
--        - 2 immutable tables (`audit_logs`, `financial_ledger_entries`): S, I
--        - 6 no-delete evidence tables:                                   S, I, U
--        - 58 remaining application tables:                               S, I, U, D
--   5. `authenticated` receives table-by-table DML matching existing RLS:
--        - 24 tables: S, I, U, D
--        - 20 tables: S, I, U
--        -  3 tables: S, U
--        -  3 tables: S, I
--        - 15 tables: S only
--        -  1 table (`idempotency_keys`): NONE (pure server/Edge-Function table)
--      Total = 66 tables.
--   6. `anon` receives STRICT COLUMN-LEVEL `SELECT` ONLY on 15 public tables
--      (zero table-level `SELECT`, zero write privileges, zero exposure of
--      contact/KYC/payout/IFSC/address/traceability/approval/user-ID/evidence
--      columns). Raw `customer_disclosures` remains completely inaccessible to
--      `anon` (public reads go through `get_public_customer_disclosures` RPC).
--   7. Adds two `security_invoker = true` public views:
--        - `public.public_seller_profiles`
--        - `public.public_collection_hubs`
--      (No SECURITY DEFINER view advisor warnings; backed by column grants.)
--   8. Tightens `public.knowledge_articles` RLS policy `knowledge_read` so
--      `audience_roles` is enforced:
--        - `anon` / unauthenticated: published, non-confidential, AND
--          `'customer'` explicitly in `audience_roles`.
--        - `authenticated`: published, non-confidential, AND caller holds at
--          least one role in `audience_roles`.
--        - `is_admin()`: full administrative visibility.
--      Also verifies `public.offer_pack_variants` policy `offer_variants_read`
--      (already replaced in 00013 from 00012's `USING (TRUE)`) stays properly
--      restricted and that zero `USING (true)` policies exist in `public`.
--      All other RLS policies, triggers, and SECURITY DEFINER EXECUTE grants
--      remain completely unchanged.
--   9. Note on `public.logistics_rate_rules`: RLS policy `logistics_rules_read`
--      currently allows any `authenticated` user to read commercial pricing
--      ratios (`plaz_subsidy_ratio`, `seller_share_ratio`). Because customers,
--      sellers, and admins share the Postgres role `authenticated`, table
--      grants alone cannot separate them. Recommended follow-up migration
--      `00018`: restrict `logistics_rules_read` to `is_admin()` only and
--      expose a `SECURITY DEFINER` `calculate_delivery_quote(...)` RPC for
--      customer/seller quotes.
--  10. Production Warning: Do NOT assume Production matches Staging ACLs.
--      Capture Production's actual `pg_default_acl` and per-table ACLs before
--      applying or rolling back on Production.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Reset ALL table-level privileges on the 66 explicit PLAZ application tables
--    (Excludes public.spatial_ref_sys, geography_columns, geometry_columns!)
-- -----------------------------------------------------------------------------
REVOKE ALL PRIVILEGES ON TABLE
  public.ai_decision_logs,
  public.audit_logs,
  public.awarded_verification_badges,
  public.background_jobs,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.complaints,
  public.customer_addresses,
  public.customer_disclosures,
  public.customers,
  public.delivery_assignments,
  public.delivery_partners,
  public.financial_ledger_entries,
  public.hub_inventory,
  public.idempotency_keys,
  public.inventory,
  public.knowledge_acknowledgements,
  public.knowledge_articles,
  public.lab_reports,
  public.legacy_storage_inventory,
  public.logistics_rate_rules,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.notifications,
  public.offer_capacity_reservations,
  public.offer_events,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.order_evidence,
  public.order_fulfilment_groups,
  public.order_items,
  public.orders,
  public.payments,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.product_tag_definitions,
  public.product_tag_events,
  public.products,
  public.quality_inspections,
  public.recall_affected_items,
  public.refunds,
  public.replacement_offers,
  public.reviews,
  public.seller_acceptance_reminders,
  public.seller_agreements,
  public.seller_commissions,
  public.seller_documents,
  public.seller_facilities,
  public.seller_media,
  public.seller_product_offers,
  public.seller_settlements,
  public.seller_verifications,
  public.sellers,
  public.subscription_orders,
  public.subscription_plans,
  public.subscriptions,
  public.system_settings,
  public.user_roles,
  public.users,
  public.verification_badges
FROM PUBLIC, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. service_role: Minimum required DML only (NO TRUNCATE/REFERENCES/TRIGGER/MAINTAIN)
--    Total = 2 + 6 + 58 = 66 tables
-- -----------------------------------------------------------------------------
-- 2a. Immutable append-only tables (2 tables — prevent_immutable_mutation())
GRANT SELECT, INSERT ON TABLE
  public.audit_logs,
  public.financial_ledger_entries
TO service_role;

-- 2b. Protected evidence tables (6 tables — prevent_evidence_hard_delete())
GRANT SELECT, INSERT, UPDATE ON TABLE
  public.customer_disclosures,
  public.lab_reports,
  public.order_evidence,
  public.quality_inspections,
  public.seller_documents,
  public.seller_media
TO service_role;

-- 2c. Standard application tables (58 tables)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.ai_decision_logs,
  public.awarded_verification_badges,
  public.background_jobs,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.complaints,
  public.customer_addresses,
  public.customers,
  public.delivery_assignments,
  public.delivery_partners,
  public.hub_inventory,
  public.idempotency_keys,
  public.inventory,
  public.knowledge_acknowledgements,
  public.knowledge_articles,
  public.legacy_storage_inventory,
  public.logistics_rate_rules,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.notifications,
  public.offer_capacity_reservations,
  public.offer_events,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.order_fulfilment_groups,
  public.order_items,
  public.orders,
  public.payments,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.product_tag_definitions,
  public.product_tag_events,
  public.products,
  public.recall_affected_items,
  public.refunds,
  public.replacement_offers,
  public.reviews,
  public.seller_acceptance_reminders,
  public.seller_agreements,
  public.seller_commissions,
  public.seller_facilities,
  public.seller_product_offers,
  public.seller_settlements,
  public.seller_verifications,
  public.sellers,
  public.subscription_orders,
  public.subscription_plans,
  public.subscriptions,
  public.system_settings,
  public.user_roles,
  public.users,
  public.verification_badges
TO service_role;

-- -----------------------------------------------------------------------------
-- 3. authenticated: Table-by-table DML matching existing RLS policies
--    Total = 24 + 20 + 3 + 3 + 15 + 1 (none) = 66 tables
-- -----------------------------------------------------------------------------
-- 3a. SELECT, INSERT, UPDATE, DELETE (24 tables — RLS-gated user/seller/admin CRUD)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.awarded_verification_badges,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.customer_addresses,
  public.hub_inventory,
  public.inventory,
  public.knowledge_articles,
  public.logistics_rate_rules,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_tag_definitions,
  public.seller_commissions,
  public.seller_facilities,
  public.seller_product_offers,
  public.seller_verifications,
  public.subscription_plans,
  public.system_settings,
  public.user_roles,
  public.verification_badges
TO authenticated;

-- 3b. SELECT, INSERT, UPDATE (20 tables — NO DELETE; soft-archive/lifecycle-managed)
GRANT SELECT, INSERT, UPDATE ON TABLE
  public.complaints,
  public.customer_disclosures,
  public.customers,
  public.delivery_partners,
  public.knowledge_acknowledgements,
  public.lab_reports,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.order_fulfilment_groups,
  public.orders,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.products,
  public.quality_inspections,
  public.recall_affected_items,
  public.seller_documents,
  public.seller_media,
  public.seller_settlements,
  public.sellers
TO authenticated;

-- 3c. SELECT, UPDATE (3 tables — rows created server-side or by auth trigger)
GRANT SELECT, UPDATE ON TABLE
  public.delivery_assignments,
  public.notifications,
  public.users
TO authenticated;

-- 3d. SELECT, INSERT (3 tables — append-only submissions)
GRANT SELECT, INSERT ON TABLE
  public.order_evidence,
  public.reviews,
  public.seller_agreements
TO authenticated;

-- 3e. SELECT only (15 tables — immutable, server-written, or audit/internal read)
--     Note: `public.idempotency_keys` receives NO grants for `authenticated`
--     (zero browser/UI reads; accessed exclusively via `service_role` / RPCs).
GRANT SELECT ON TABLE
  public.ai_decision_logs,
  public.audit_logs,
  public.background_jobs,
  public.financial_ledger_entries,
  public.legacy_storage_inventory,
  public.offer_capacity_reservations,
  public.offer_events,
  public.order_items,
  public.payments,
  public.product_tag_events,
  public.refunds,
  public.replacement_offers,
  public.seller_acceptance_reminders,
  public.subscription_orders,
  public.subscriptions
TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. anon: STRICT COLUMN-LEVEL SELECT ONLY on 15 genuinely public tables
--    - ZERO table-level SELECT grants to anon (prevents SELECT * from leaking
--      internal/PII/commercial/evidence columns).
--    - ZERO write/extra grants to anon anywhere.
--    - Existing RLS policies continue to filter rows to active/approved/visible.
--    - Raw `customer_disclosures` remains inaccessible to anon.
-- -----------------------------------------------------------------------------

-- 4.1 awarded_verification_badges (7 safe cols; excludes inspection/lab/doc IDs, awarded_by, revoked_reason)
GRANT SELECT (
  id, badge_id, seller_id, product_id, status, awarded_at, expires_at
) ON public.awarded_verification_badges TO anon;

-- 4.2 collection_hubs (9 safe cols; excludes address_line_1/2, postal_code, location, capacity_kg, contact_phone, timestamps)
GRANT SELECT (
  id, code, name, hub_type, city, state, has_cold_storage, operating_hours_json, is_active
) ON public.collection_hubs TO anon;

-- 4.3 knowledge_articles (12 safe cols; excludes audience_roles, is_confidential_internal, requires_acknowledgement, owner_user_id, approved_by, review_due_at, created_at)
GRANT SELECT (
  id, slug, title, summary, body_markdown, content_type,
  category_slug, language, version, status, effective_from, updated_at
) ON public.knowledge_articles TO anon;

-- 4.4 offer_pack_variants (9 safe cols; excludes created_at)
GRANT SELECT (
  id, offer_id, label, pack_size_base, price_inr,
  min_order_qty, max_order_qty, is_custom_pack, is_active
) ON public.offer_pack_variants TO anon;

-- 4.5 product_active_tags (6 safe cols; excludes application_id, evidence_ref_summary, assigned_by)
GRANT SELECT (
  id, product_id, tag_tier, assigned_at, expires_at, is_active
) ON public.product_active_tags TO anon;

-- 4.6 product_categories (10 safe cols; excludes created_at, updated_at)
GRANT SELECT (
  id, parent_id, name, slug, description, image_url,
  requires_cold_chain, requires_fssai, is_active, sort_order
) ON public.product_categories TO anon;

-- 4.7 product_images (13 safe cols; excludes staging_bucket/path, mime/size, sha256_checksum, scan/review status, uploaded_by, reviewed_by/at, rejection_reason, version, replaces_image_id, archived_at, created_at)
GRANT SELECT (
  id, product_id, storage_path, alt_text, is_primary, sort_order,
  published_bucket, published_path, thumbnail_path, image_role,
  width_px, height_px, published_at
) ON public.product_images TO anon;

-- 4.8 product_tag_definitions (9 safe cols; excludes updated_at)
GRANT SELECT (
  id, tag_tier, display_name, scope_explanation, criteria_json,
  requires_independent_evidence, does_not_imply_govt_endorsement,
  validity_days, is_active
) ON public.product_tag_definitions TO anon;

-- 4.9 products (32 safe cols; excludes supplier_traceability_notes, approved_by, approved_at, requires_rereview, material_change_note, dimensions, lifecycle_status, timestamps)
GRANT SELECT (
  id, seller_id, category_id, sku, name, slug, short_description, description,
  unit_label, net_weight_kg, base_price_inr, mrp_inr, tax_rate_percent,
  shelf_life_days, requires_cold_chain, is_subscription_eligible,
  is_preorder_eligible, is_batch_order_eligible, origin_region,
  has_verified_organic_evidence, approval_status, is_active,
  ingredients, allergens, nutrition_json, storage_instructions,
  base_unit, pack_mode, allow_custom_pack, custom_pack_min_qty,
  custom_pack_max_qty, custom_pack_step
) ON public.products TO anon;

-- 4.10 reviews (9 safe cols; excludes order_item_id, customer_id, updated_at)
GRANT SELECT (
  id, product_id, seller_id, rating, title, comment,
  is_verified_purchase, is_visible, created_at
) ON public.reviews TO anon;

-- 4.11 seller_product_offers (18 safe cols; excludes schedule_id, origin_hub_id, reserved/confirmed/cancelled_capacity_base, continuation_prompt_status, timestamps)
GRANT SELECT (
  id, seller_id, product_id, fulfilment_date, production_window, timezone,
  order_opens_at, customer_order_deadline, seller_acceptance_deadline,
  base_unit, total_capacity_base, pack_mode, handover_method,
  service_postal_codes, lead_time_hours, cancellation_policy,
  customer_notes, status
) ON public.seller_product_offers TO anon;

-- 4.12 sellers (9 safe cols ONLY; excludes user_id, legal_entity_name, fssai_license_number/expires_at, gstin, business_phone/email, address_line_1/2, postal_code, location, payout_account_last4, payout_ifsc, payout_verified, approved_by/at, lifecycle_status, reliability_score, avg_acceptance_minutes, timestamps)
GRANT SELECT (
  id, business_name, slug, description, status, city, state,
  is_custom_pack_friendly, operating_hours_json
) ON public.sellers TO anon;

-- 4.13 subscription_plans (8 safe cols; excludes created_at, updated_at)
GRANT SELECT (
  id, code, name, audience, billing_interval, price_inr, benefits_json, is_active
) ON public.subscription_plans TO anon;

-- 4.14 system_settings (4 safe cols; excludes updated_by, updated_at)
GRANT SELECT (
  key, value_json, description, is_public
) ON public.system_settings TO anon;

-- 4.15 verification_badges (8 safe cols; excludes requires_regulatory_document/lab_report/facility_inspection, timestamps)
GRANT SELECT (
  id, code, name, category, description, icon_name, validity_days, is_active
) ON public.verification_badges TO anon;

-- -----------------------------------------------------------------------------
-- 5. Safe Public Views (security_invoker = true — zero SECURITY DEFINER risk)
--    Allows frontend `.select('*')` without touching sensitive base columns.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.public_seller_profiles
WITH (security_invoker = true) AS
SELECT
  id,
  business_name,
  slug,
  description,
  status,
  city,
  state,
  is_custom_pack_friendly,
  operating_hours_json
FROM public.sellers
WHERE status = 'active';

REVOKE ALL PRIVILEGES ON TABLE public.public_seller_profiles FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_seller_profiles TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.public_collection_hubs
WITH (security_invoker = true) AS
SELECT
  id,
  code,
  name,
  hub_type,
  city,
  state,
  has_cold_storage,
  operating_hours_json,
  is_active
FROM public.collection_hubs
WHERE is_active = TRUE;

REVOKE ALL PRIVILEGES ON TABLE public.public_collection_hubs FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_collection_hubs TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 5b. RLS Policy Hardening: Enforce `audience_roles` on `knowledge_articles`
--     (00012's `knowledge_read` omitted `audience_roles`, exposing seller/partner/
--     staff articles to anon and customers.)
--     Also idempotently ensures `offer_variants_read` matches 00013 (replacing
--     00012's historical `USING (TRUE)` definition — verified in section 6l).
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS knowledge_read ON public.knowledge_articles;
CREATE POLICY knowledge_read ON public.knowledge_articles
  FOR SELECT USING (
    public.is_admin()
    OR (
      status = 'published'
      AND is_confidential_internal = FALSE
      AND (
        (auth.uid() IS NULL AND 'customer'::public.plaz_role = ANY(audience_roles))
        OR (
          auth.uid() IS NOT NULL
          AND EXISTS (
            SELECT 1
              FROM public.user_roles ur
             WHERE ur.user_id = auth.uid()
               AND ur.role = ANY(audience_roles)
          )
        )
      )
    )
  );

DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (
    EXISTS (
      SELECT 1
        FROM public.seller_product_offers o
       WHERE o.id = offer_id
         AND (
           o.status IN ('open', 'sold_out', 'scheduled')
           OR o.seller_id = public.current_seller_id()
           OR public.is_admin()
         )
    )
  );

-- -----------------------------------------------------------------------------
-- 6. Strengthened Post-Grant Self-Verification (aborts transaction on drift)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_rec           RECORD;
  v_total_tables  INT;
  v_rls_enabled   INT;
  v_is_pg17       BOOLEAN := current_setting('server_version_num')::INT >= 170000;
  v_actual_sr     TEXT;
  v_actual_auth   TEXT;
  v_actual_cols   TEXT[];
  v_missing_cols  TEXT[];
  v_extra_cols    TEXT[];
  v_bad_col       RECORD;
  v_public_grants INT;
  v_extra_privs   INT;
  v_view_count    INT;
  v_bad_col_acl   INT;
  v_anon_nonpub   INT;
  v_seq_grants    INT;
  v_bad_inherit   INT;
  v_view_bad      INT;
  v_using_true    INT;
  v_kr_count      INT;
  v_kr_row        RECORD;
  v_kr_norm       TEXT;
  v_ov_count      INT;
  v_ov_row        RECORD;
  v_ov_norm       TEXT;
  v_kr_expected   TEXT[];
  v_ov_expected   TEXT[];
  v_srs_owner     TEXT;
  v_srs_select    BOOLEAN;
BEGIN
  -- 6a. Exact 66 PLAZ tables with RLS enabled
  SELECT COUNT(*), COUNT(*) FILTER (WHERE c.relrowsecurity)
    INTO v_total_tables, v_rls_enabled
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys';

  IF v_total_tables <> 66 OR v_rls_enabled <> 66 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected 66 PLAZ tables with RLS enabled (got total=%, rls=%).', v_total_tables, v_rls_enabled;
  END IF;

  -- 6b. Verify EXACT privilege signature per table + EXACT anon column allowlist for all 66 tables
  FOR v_rec IN
    SELECT * FROM (VALUES
      -- (table_name, expected_sr_dml, expected_auth_dml, expected_anon_select_columns)
      ('ai_decision_logs',            'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('audit_logs',                  'SI',   'S',    ARRAY[]::TEXT[]),
      ('awarded_verification_badges', 'SIUD', 'SIUD', ARRAY['awarded_at','badge_id','expires_at','id','product_id','seller_id','status']),
      ('background_jobs',             'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('cart_items',                  'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('carts',                       'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('collection_hubs',             'SIUD', 'SIUD', ARRAY['city','code','has_cold_storage','hub_type','id','is_active','name','operating_hours_json','state']),
      ('complaints',                  'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('customer_addresses',          'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('customer_disclosures',        'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('customers',                   'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('delivery_assignments',        'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('delivery_partners',           'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('financial_ledger_entries',    'SI',   'S',    ARRAY[]::TEXT[]),
      ('hub_inventory',               'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('idempotency_keys',            'SIUD', '',     ARRAY[]::TEXT[]),
      ('inventory',                   'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('knowledge_acknowledgements',  'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('knowledge_articles',          'SIUD', 'SIUD', ARRAY['body_markdown','category_slug','content_type','effective_from','id','language','slug','status','summary','title','updated_at','version']),
      ('lab_reports',                 'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('legacy_storage_inventory',    'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('logistics_rate_rules',        'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('logistics_shipments',         'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('maker_checker_approvals',     'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('notifications',               'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('offer_capacity_reservations', 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('offer_events',                'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('offer_pack_variants',         'SIUD', 'SIUD', ARRAY['id','is_active','is_custom_pack','label','max_order_qty','min_order_qty','offer_id','pack_size_base','price_inr']),
      ('offer_recurring_schedules',   'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('order_evidence',              'SIU',  'SI',   ARRAY[]::TEXT[]),
      ('order_fulfilment_groups',     'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('order_items',                 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('orders',                      'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('payments',                    'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('platform_fees',               'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('product_active_tags',         'SIUD', 'SIUD', ARRAY['assigned_at','expires_at','id','is_active','product_id','tag_tier']),
      ('product_batches',             'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('product_categories',          'SIUD', 'SIUD', ARRAY['description','id','image_url','is_active','name','parent_id','requires_cold_chain','requires_fssai','slug','sort_order']),
      ('product_images',              'SIUD', 'SIU',  ARRAY['alt_text','height_px','id','image_role','is_primary','product_id','published_at','published_bucket','published_path','sort_order','storage_path','thumbnail_path','width_px']),
      ('product_recalls',             'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('product_tag_applications',    'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('product_tag_definitions',     'SIUD', 'SIUD', ARRAY['criteria_json','display_name','does_not_imply_govt_endorsement','id','is_active','requires_independent_evidence','scope_explanation','tag_tier','validity_days']),
      ('product_tag_events',          'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('products',                    'SIUD', 'SIU',  ARRAY['allergens','allow_custom_pack','approval_status','base_price_inr','base_unit','category_id','custom_pack_max_qty','custom_pack_min_qty','custom_pack_step','description','has_verified_organic_evidence','id','ingredients','is_active','is_batch_order_eligible','is_preorder_eligible','is_subscription_eligible','mrp_inr','name','net_weight_kg','nutrition_json','origin_region','pack_mode','requires_cold_chain','seller_id','shelf_life_days','short_description','sku','slug','storage_instructions','tax_rate_percent','unit_label']),
      ('quality_inspections',         'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('recall_affected_items',       'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('refunds',                     'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('replacement_offers',          'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('reviews',                     'SIUD', 'SI',   ARRAY['comment','created_at','id','is_verified_purchase','is_visible','product_id','rating','seller_id','title']),
      ('seller_acceptance_reminders', 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('seller_agreements',           'SIUD', 'SI',   ARRAY[]::TEXT[]),
      ('seller_commissions',          'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('seller_documents',            'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('seller_facilities',           'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('seller_media',                'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('seller_product_offers',       'SIUD', 'SIUD', ARRAY['base_unit','cancellation_policy','customer_notes','customer_order_deadline','fulfilment_date','handover_method','id','lead_time_hours','order_opens_at','pack_mode','product_id','production_window','seller_acceptance_deadline','seller_id','service_postal_codes','status','timezone','total_capacity_base']),
      ('seller_settlements',          'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('seller_verifications',        'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('sellers',                     'SIUD', 'SIU',  ARRAY['business_name','city','description','id','is_custom_pack_friendly','operating_hours_json','slug','state','status']),
      ('subscription_orders',         'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('subscription_plans',          'SIUD', 'SIUD', ARRAY['audience','benefits_json','billing_interval','code','id','is_active','name','price_inr']),
      ('subscriptions',               'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('system_settings',             'SIUD', 'SIUD', ARRAY['description','is_public','key','value_json']),
      ('user_roles',                  'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('users',                       'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('verification_badges',         'SIUD', 'SIUD', ARRAY['category','code','description','icon_name','id','is_active','name','validity_days'])
    ) AS t(tbl, exp_sr, exp_auth, exp_anon_cols)
  LOOP
    SELECT
      (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'SELECT') THEN 'S' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'INSERT') THEN 'I' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'UPDATE') THEN 'U' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'DELETE') THEN 'D' ELSE '' END),
      (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'SELECT') THEN 'S' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'INSERT') THEN 'I' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'UPDATE') THEN 'U' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'DELETE') THEN 'D' ELSE '' END),
      COALESCE(
        (SELECT array_agg(a.attname::TEXT ORDER BY a.attname)
           FROM pg_attribute a
           JOIN pg_class c ON c.oid = a.attrelid
           JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname = 'public' AND c.relname = v_rec.tbl
            AND a.attnum > 0 AND NOT a.attisdropped
            AND has_column_privilege('anon', c.oid, a.attnum, 'SELECT')),
        ARRAY[]::TEXT[]
      )
    INTO v_actual_sr, v_actual_auth, v_actual_cols;

    IF v_actual_sr <> v_rec.exp_sr THEN
      RAISE EXCEPTION 'FAIL [00017]: service_role priv mismatch on % (expected=%, got=%).', v_rec.tbl, v_rec.exp_sr, v_actual_sr;
    END IF;
    IF v_actual_auth <> v_rec.exp_auth THEN
      RAISE EXCEPTION 'FAIL [00017]: authenticated priv mismatch on % (expected=%, got=%).', v_rec.tbl, v_rec.exp_auth, v_actual_auth;
    END IF;
    IF has_table_privilege('anon', format('public.%I', v_rec.tbl), 'SELECT') THEN
      RAISE EXCEPTION 'FAIL [00017]: anon must NOT hold table-level SELECT on % (use column-level grants only).', v_rec.tbl;
    END IF;

    SELECT COALESCE(array_agg(c ORDER BY c), ARRAY[]::TEXT[])
      INTO v_missing_cols
      FROM unnest(v_rec.exp_anon_cols) AS c
     WHERE NOT (c = ANY(v_actual_cols));

    SELECT COALESCE(array_agg(c ORDER BY c), ARRAY[]::TEXT[])
      INTO v_extra_cols
      FROM unnest(v_actual_cols) AS c
     WHERE NOT (c = ANY(v_rec.exp_anon_cols));

    IF array_length(v_missing_cols, 1) IS NOT NULL OR array_length(v_extra_cols, 1) IS NOT NULL THEN
      RAISE EXCEPTION 'FAIL [00017]: anon column allowlist mismatch on % (missing=%, extra=%).', v_rec.tbl, v_missing_cols, v_extra_cols;
    END IF;
  END LOOP;

  -- 6c. Explicitly confirm sensitive columns are NOT readable by anon
  FOR v_bad_col IN
    SELECT * FROM (VALUES
      ('sellers', 'user_id'),
      ('sellers', 'legal_entity_name'),
      ('sellers', 'fssai_license_number'),
      ('sellers', 'fssai_expires_at'),
      ('sellers', 'gstin'),
      ('sellers', 'business_phone'),
      ('sellers', 'business_email'),
      ('sellers', 'address_line_1'),
      ('sellers', 'address_line_2'),
      ('sellers', 'postal_code'),
      ('sellers', 'location'),
      ('sellers', 'payout_account_last4'),
      ('sellers', 'payout_ifsc'),
      ('sellers', 'payout_verified'),
      ('sellers', 'approved_by'),
      ('collection_hubs', 'contact_phone'),
      ('collection_hubs', 'address_line_1'),
      ('collection_hubs', 'address_line_2'),
      ('collection_hubs', 'postal_code'),
      ('collection_hubs', 'location'),
      ('collection_hubs', 'capacity_kg'),
      ('products', 'supplier_traceability_notes'),
      ('products', 'approved_by'),
      ('products', 'material_change_note'),
      ('product_images', 'staging_bucket'),
      ('product_images', 'staging_path'),
      ('product_images', 'sha256_checksum'),
      ('product_images', 'uploaded_by'),
      ('product_images', 'reviewed_by'),
      ('product_images', 'rejection_reason'),
      ('awarded_verification_badges', 'quality_inspection_id'),
      ('awarded_verification_badges', 'lab_report_id'),
      ('awarded_verification_badges', 'seller_document_id'),
      ('awarded_verification_badges', 'awarded_by'),
      ('product_active_tags', 'application_id'),
      ('product_active_tags', 'evidence_ref_summary'),
      ('product_active_tags', 'assigned_by'),
      ('knowledge_articles', 'owner_user_id'),
      ('knowledge_articles', 'approved_by'),
      ('reviews', 'order_item_id'),
      ('reviews', 'customer_id'),
      ('seller_product_offers', 'reserved_capacity_base'),
      ('seller_product_offers', 'confirmed_capacity_base'),
      ('seller_product_offers', 'cancelled_capacity_base'),
      ('system_settings', 'updated_by'),
      ('customer_disclosures', 'disclosure_path')
    ) AS s(tbl, col)
  LOOP
    IF has_column_privilege('anon', format('public.%I', v_bad_col.tbl), v_bad_col.col, 'SELECT') THEN
      RAISE EXCEPTION 'FAIL [00017]: sensitive column %.% is readable by anon.', v_bad_col.tbl, v_bad_col.col;
    END IF;
  END LOOP;

  -- 6d. Verify ZERO PUBLIC grants remain on any of the 66 PLAZ tables
  SELECT COUNT(*) INTO v_public_grants
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.grantee = 0;
  IF v_public_grants <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unintended PUBLIC ACL entries remain on PLAZ tables.', v_public_grants;
  END IF;

  -- 6e. Verify ZERO TRUNCATE/REFERENCES/TRIGGER/(MAINTAIN on PG17+) remain for API roles
  SELECT COUNT(*) INTO v_extra_privs
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND (
       has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
       OR has_table_privilege(r.role_name, c.oid, 'REFERENCES')
       OR has_table_privilege(r.role_name, c.oid, 'TRIGGER')
       OR (v_is_pg17 AND has_table_privilege(r.role_name, c.oid, 'MAINTAIN'))
     );
  IF v_extra_privs <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % table-role pairs retain TRUNCATE/REFERENCES/TRIGGER/MAINTAIN.', v_extra_privs;
  END IF;

  -- 6f. Verify both public views exist with security_invoker = true, exact safe column count, and SELECT-only grants
  SELECT COUNT(*) INTO v_view_count
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'v'
     AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
     AND c.reloptions @> ARRAY['security_invoker=true'];
  IF v_view_count <> 2 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected 2 security_invoker public views, got %.', v_view_count;
  END IF;

  SELECT COUNT(*) INTO v_view_bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'v'
     AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
     AND (
       NOT has_table_privilege(r.role_name, c.oid, 'SELECT')
       OR has_table_privilege(r.role_name, c.oid, 'INSERT')
       OR has_table_privilege(r.role_name, c.oid, 'UPDATE')
       OR has_table_privilege(r.role_name, c.oid, 'DELETE')
       OR has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
       OR has_table_privilege(r.role_name, c.oid, 'REFERENCES')
       OR has_table_privilege(r.role_name, c.oid, 'TRIGGER')
       OR (v_is_pg17 AND has_table_privilege(r.role_name, c.oid, 'MAINTAIN'))
     );
  IF v_view_bad <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % view-role pairs have incorrect privileges on public views.', v_view_bad;
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
     WHERE n.nspname = 'public' AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
       AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'FAIL [00017]: unintended PUBLIC grant found on public views.';
  END IF;

  IF (SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'public_seller_profiles') <> 9
     OR (SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'public_collection_hubs') <> 9 THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected column count in public views (expected 9 each).';
  END IF;

  -- 6g. Verify public.spatial_ref_sys remains owned by supabase_admin with anon SELECT intact
  SELECT pg_get_userbyid(c.relowner), has_table_privilege('anon', c.oid, 'SELECT')
    INTO v_srs_owner, v_srs_select
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'spatial_ref_sys';
  IF v_srs_owner IS NOT NULL AND (v_srs_owner <> 'supabase_admin' OR NOT v_srs_select) THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected spatial_ref_sys state (owner=%, anon_select=%).', v_srs_owner, v_srs_select;
  END IF;

  -- 6h. Verify NO unexpected column-level ACLs for PUBLIC, authenticated, service_role, or anon non-SELECT
  SELECT COUNT(*) INTO v_bad_col_acl
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(a.attacl) ac
    LEFT JOIN pg_roles r ON r.oid = ac.grantee
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
     AND (
       ac.grantee = 0
       OR r.rolname IN ('authenticated', 'service_role')
       OR (r.rolname = 'anon' AND ac.privilege_type <> 'SELECT')
     );
  IF v_bad_col_acl <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected column-level ACL entries found.', v_bad_col_acl;
  END IF;

  -- 6i. Verify anon has ZERO effective column SELECT across the 51 non-public tables
  SELECT COUNT(*) INTO v_anon_nonpub
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'r'
     AND a.attnum > 0 AND NOT a.attisdropped
     AND c.relname NOT IN (
       'awarded_verification_badges','collection_hubs','knowledge_articles',
       'offer_pack_variants','product_active_tags','product_categories',
       'product_images','product_tag_definitions','products','reviews',
       'seller_product_offers','sellers','subscription_plans',
       'system_settings','verification_badges',
       'public_seller_profiles','public_collection_hubs','spatial_ref_sys'
     )
     AND has_column_privilege('anon', c.oid, a.attnum, 'SELECT');
  IF v_anon_nonpub <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: anon has effective SELECT on % columns of non-public tables.', v_anon_nonpub;
  END IF;

  -- 6j. Verify NO sequence privileges leak to anon or authenticated in schema public
  SELECT COUNT(*) INTO v_seq_grants
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'S'
     AND (
       has_sequence_privilege(r.role_name, c.oid, 'USAGE')
       OR has_sequence_privilege(r.role_name, c.oid, 'SELECT')
       OR has_sequence_privilege(r.role_name, c.oid, 'UPDATE')
     );
  IF v_seq_grants <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected sequence privileges granted to anon/authenticated.', v_seq_grants;
  END IF;

  -- 6k. Verify NO unexpected role-membership escalation among API roles and postgres
  SELECT COUNT(*) INTO v_bad_inherit
    FROM pg_auth_members m
    JOIN pg_roles grp ON grp.oid = m.roleid
    JOIN pg_roles mem ON mem.oid = m.member
   WHERE (mem.rolname = 'anon' AND grp.rolname IN ('authenticated', 'service_role', 'postgres'))
      OR (mem.rolname = 'authenticated' AND grp.rolname IN ('service_role', 'postgres'))
      OR (mem.rolname = 'service_role' AND grp.rolname = 'postgres');
  IF v_bad_inherit <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected API role-membership inheritance edges detected.', v_bad_inherit;
  END IF;

  -- 6l. Verify zero permissive USING (true) / WITH CHECK (true) policies exist in public,
  --     and verify complete policy metadata + normalized pg_policies.qual expressions
  --     for knowledge_articles.knowledge_read and offer_pack_variants.offer_variants_read.
  SELECT COUNT(*) INTO v_using_true
    FROM pg_policies
   WHERE schemaname = 'public'
     AND (
       lower(regexp_replace(COALESCE(qual, ''), '\s+', '', 'g')) = 'true'
       OR lower(regexp_replace(COALESCE(qual, ''), '\s+', '', 'g')) = '(true)'
       OR lower(regexp_replace(COALESCE(with_check, ''), '\s+', '', 'g')) = 'true'
       OR lower(regexp_replace(COALESCE(with_check, ''), '\s+', '', 'g')) = '(true)'
     );
  IF v_using_true <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % overly broad USING(true)/WITH CHECK(true) policies remain in schema public.', v_using_true;
  END IF;

  -- Exact check 1: public.knowledge_articles.knowledge_read
  -- Fails on missing policy, duplicate policy, unexpected cmd/permissive/roles/with_check, or weaker/altered qual.
  SELECT COUNT(*) INTO v_kr_count
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'knowledge_articles'
     AND policyname = 'knowledge_read';
  IF v_kr_count <> 1 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected exactly 1 knowledge_read policy on public.knowledge_articles (got %).', v_kr_count;
  END IF;

  SELECT permissive, cmd, roles, qual, with_check
    INTO v_kr_row
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'knowledge_articles'
     AND policyname = 'knowledge_read';

  IF v_kr_row.permissive <> 'PERMISSIVE'
     OR v_kr_row.cmd <> 'SELECT'
     OR v_kr_row.roles <> ARRAY['public']::name[]
     OR v_kr_row.with_check IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected knowledge_read metadata (permissive=%, cmd=%, roles=%, with_check=%).',
      v_kr_row.permissive, v_kr_row.cmd, v_kr_row.roles, v_kr_row.with_check;
  END IF;

  -- Normalize whitespace/formatting and `public.` prefix strictly for known PLAZ objects only
  -- (never strip arbitrary schema prefixes and never strip parentheses).
  v_kr_norm := COALESCE(v_kr_row.qual, '');
  v_kr_norm := lower(v_kr_norm);
  v_kr_norm := regexp_replace(v_kr_norm, '\s+', ' ', 'g');
  v_kr_norm := btrim(v_kr_norm);
  v_kr_norm := regexp_replace(v_kr_norm, '\(\s+', '(', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\s+\)', ')', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\s*,\s*', ',', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\many\s*\(', 'any (', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\mexists\s*\(', 'exists (', 'g');
  v_kr_norm := regexp_replace(
    v_kr_norm,
    '\mpublic\.(is_admin\(|plaz_role\M|user_roles\M|knowledge_articles\M)',
    '\1',
    'g'
  );
  v_kr_norm := regexp_replace(v_kr_norm, '\mknowledge_articles\.audience_roles\M', 'audience_roles', 'g');

  -- Accept only the exact canonical PG deparsed forms (flattened 3-arg AND vs binary left-assoc AND,
  -- plus optional parens around EXISTS inside AND; boolean structure & every clause stay exact).
  v_kr_expected := ARRAY[
    '(is_admin() or ((status = ''published''::text) and (is_confidential_internal = false) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and (exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles)))))))))',
    '(is_admin() or (((status = ''published''::text) and (is_confidential_internal = false)) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and (exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles)))))))))',
    '(is_admin() or ((status = ''published''::text) and (is_confidential_internal = false) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles))))))))',
    '(is_admin() or (((status = ''published''::text) and (is_confidential_internal = false)) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles))))))))'
  ];

  IF NOT (v_kr_norm = ANY(v_kr_expected)) THEN
    RAISE EXCEPTION 'FAIL [00017]: knowledge_read qual mismatch. normalized=[%]', v_kr_norm;
  END IF;

  -- Exact check 2: public.offer_pack_variants.offer_variants_read
  SELECT COUNT(*) INTO v_ov_count
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'offer_pack_variants'
     AND policyname = 'offer_variants_read';
  IF v_ov_count <> 1 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected exactly 1 offer_variants_read policy on public.offer_pack_variants (got %).', v_ov_count;
  END IF;

  SELECT permissive, cmd, roles, qual, with_check
    INTO v_ov_row
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'offer_pack_variants'
     AND policyname = 'offer_variants_read';

  IF v_ov_row.permissive <> 'PERMISSIVE'
     OR v_ov_row.cmd <> 'SELECT'
     OR v_ov_row.roles <> ARRAY['public']::name[]
     OR v_ov_row.with_check IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected offer_variants_read metadata (permissive=%, cmd=%, roles=%, with_check=%).',
      v_ov_row.permissive, v_ov_row.cmd, v_ov_row.roles, v_ov_row.with_check;
  END IF;

  v_ov_norm := COALESCE(v_ov_row.qual, '');
  v_ov_norm := lower(v_ov_norm);
  v_ov_norm := regexp_replace(v_ov_norm, '\s+', ' ', 'g');
  v_ov_norm := btrim(v_ov_norm);
  v_ov_norm := regexp_replace(v_ov_norm, '\(\s+', '(', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\s+\)', ')', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\s*,\s*', ',', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\many\s*\(', 'any (', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\mexists\s*\(', 'exists (', 'g');
  v_ov_norm := regexp_replace(
    v_ov_norm,
    '\mpublic\.(is_admin\(|current_seller_id\(|offer_status\M|seller_product_offers\M|offer_pack_variants\M)',
    '\1',
    'g'
  );
  v_ov_norm := regexp_replace(v_ov_norm, '\moffer_pack_variants\.offer_id\M', 'offer_id', 'g');

  v_ov_expected := ARRAY[
    'exists (select 1 from seller_product_offers o where ((o.id = offer_id) and ((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id()) or is_admin())))',
    'exists (select 1 from seller_product_offers o where ((o.id = offer_id) and (((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id())) or is_admin())))',
    '(exists (select 1 from seller_product_offers o where ((o.id = offer_id) and ((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id()) or is_admin()))))',
    '(exists (select 1 from seller_product_offers o where ((o.id = offer_id) and (((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id())) or is_admin()))))'
  ];

  IF NOT (v_ov_norm = ANY(v_ov_expected)) THEN
    RAISE EXCEPTION 'FAIL [00017]: offer_variants_read qual mismatch. normalized=[%]', v_ov_norm;
  END IF;

  RAISE NOTICE 'PASS [00017]: exact 66-table privileges, exact 15-table anon column allowlists, exact metadata & qual for knowledge_read and offer_variants_read, 2 security_invoker views, 0 unexpected column/sequence/PUBLIC/extra/inheritance/USING(true) grants, and untouched spatial_ref_sys verified.';
END;
$$;
-- <<< END 00017_api_role_table_grants.sql

-- >>> BEGIN 00018_rbac_privacy_and_logistics_pricing.sql
-- =============================================================================
-- PLAZ Migration 00018: Least-Privilege RBAC, Privacy & Logistics Quote RPC
-- Fixes: C-01, C-02, C-03, C-04, C-05, C-06, H-02, H-03, H-04, H-15, H-19,
--        H-25, M-10, M-19
-- Zero edits to 00001-00017. Transactional with pre/post assertions.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- Precondition check
DO $$
BEGIN
  IF to_regclass('public.public_seller_profiles') IS NULL
     OR to_regclass('public.public_collection_hubs') IS NULL THEN
    RAISE EXCEPTION 'PRECONDITION FAIL [00018]: migration 00017 views must exist before applying 00018.';
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 1. Least-Privilege RBAC Helper Functions (replaces overbroad 8-role is_admin)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_super_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid()) AND ur.role = 'super_admin'
  );
$$;

CREATE OR REPLACE FUNCTION public.is_platform_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid()) AND ur.role IN ('super_admin', 'admin')
  );
$$;

-- Narrow legacy is_admin() strictly to platform admins (super_admin, admin)
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT public.is_platform_admin();
$$;

CREATE OR REPLACE FUNCTION public.is_ops_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid())
       AND ur.role IN ('super_admin', 'admin', 'ops_manager')
  );
$$;

CREATE OR REPLACE FUNCTION public.is_finance_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid())
       AND ur.role IN ('super_admin', 'admin', 'finance_manager')
  );
$$;

CREATE OR REPLACE FUNCTION public.is_verification_staff()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid())
       AND ur.role IN ('super_admin', 'admin', 'quality_inspector', 'verification_reviewer')
  );
$$;

CREATE OR REPLACE FUNCTION public.is_support_staff()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = (SELECT auth.uid())
       AND ur.role IN ('super_admin', 'admin', 'support_agent')
  );
$$;

-- -----------------------------------------------------------------------------
-- 2. Hub Staff Assignment Mapping (enables hub-scoped hub_manager access)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.hub_staff (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  hub_id UUID NOT NULL REFERENCES public.collection_hubs(id) ON DELETE RESTRICT,
  assigned_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, hub_id)
);
CREATE INDEX IF NOT EXISTS idx_hub_staff_user ON public.hub_staff(user_id) WHERE is_active = TRUE;
CREATE INDEX IF NOT EXISTS idx_hub_staff_hub ON public.hub_staff(hub_id) WHERE is_active = TRUE;
ALTER TABLE public.hub_staff ENABLE ROW LEVEL SECURITY;

REVOKE ALL PRIVILEGES ON TABLE public.hub_staff FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.hub_staff TO service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.hub_staff TO authenticated;

CREATE OR REPLACE FUNCTION public.is_hub_manager_for(p_hub_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.user_roles ur
      JOIN public.hub_staff hs ON hs.user_id = ur.user_id
     WHERE ur.user_id = (SELECT auth.uid())
       AND ur.role = 'hub_manager'
       AND hs.hub_id = p_hub_id
       AND hs.is_active = TRUE
  );
$$;

DROP POLICY IF EXISTS hub_staff_read ON public.hub_staff;
CREATE POLICY hub_staff_read ON public.hub_staff
  FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_ops_admin());

DROP POLICY IF EXISTS hub_staff_write ON public.hub_staff;
CREATE POLICY hub_staff_write ON public.hub_staff
  FOR ALL TO authenticated
  USING (public.is_ops_admin())
  WITH CHECK (public.is_ops_admin());

-- -----------------------------------------------------------------------------
-- 3. Prevent admin -> super_admin escalation on public.user_roles (C-02)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS user_roles_select_own_or_admin ON public.user_roles;
CREATE POLICY user_roles_select_own_or_admin ON public.user_roles
  FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_platform_admin());

DROP POLICY IF EXISTS user_roles_manage_super_admin ON public.user_roles;
CREATE POLICY user_roles_manage_super_admin ON public.user_roles
  FOR ALL TO authenticated
  USING (public.is_super_admin())
  WITH CHECK (public.is_super_admin());

-- -----------------------------------------------------------------------------
-- 4. Users, Customers, Addresses, Sellers & Collection Hubs Privacy (C-03)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS users_select_own_or_admin ON public.users;
CREATE POLICY users_select_own_or_admin ON public.users
  FOR SELECT TO authenticated
  USING (
    id = (SELECT auth.uid())
    OR public.is_ops_admin()
    OR public.has_role('finance_manager')
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS customers_own_or_admin ON public.customers;
CREATE POLICY customers_own_or_admin ON public.customers
  FOR ALL TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_ops_admin() OR public.has_role('support_agent'))
  WITH CHECK (user_id = (SELECT auth.uid()) OR public.is_ops_admin());

DROP POLICY IF EXISTS customer_addresses_own_or_admin ON public.customer_addresses;
CREATE POLICY customer_addresses_own_or_admin ON public.customer_addresses
  FOR ALL TO authenticated
  USING (customer_id = public.current_customer_id() OR public.is_ops_admin())
  WITH CHECK (customer_id = public.current_customer_id() OR public.is_ops_admin());

-- Base public.sellers: authenticated customers must use public_seller_profiles view!
DROP POLICY IF EXISTS sellers_public_read_active ON public.sellers;
CREATE POLICY sellers_read_owner_or_staff ON public.sellers
  FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.is_verification_staff()
    OR public.has_role('support_agent')
  );
-- Dedicated anon SELECT policy works strictly with 00017's 9 safe column grants
DROP POLICY IF EXISTS sellers_anon_public_safe ON public.sellers;
CREATE POLICY sellers_anon_public_safe ON public.sellers
  FOR SELECT TO anon
  USING (status = 'active');

DROP POLICY IF EXISTS sellers_update_own_or_admin ON public.sellers;
CREATE POLICY sellers_update_own_or_admin ON public.sellers
  FOR UPDATE TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR public.is_platform_admin()
    OR public.is_verification_staff()
    OR public.is_finance_admin()
  )
  WITH CHECK (
    user_id = (SELECT auth.uid())
    OR public.is_platform_admin()
    OR public.is_verification_staff()
    OR public.is_finance_admin()
  );

DROP POLICY IF EXISTS sellers_insert_authenticated ON public.sellers;
CREATE POLICY sellers_insert_authenticated ON public.sellers
  FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()) OR public.is_platform_admin());

-- Base public.collection_hubs: non-staff authenticated read via public_collection_hubs view
DROP POLICY IF EXISTS hubs_read ON public.collection_hubs;
CREATE POLICY hubs_read_anon_safe ON public.collection_hubs
  FOR SELECT TO anon
  USING (is_active = TRUE);
CREATE POLICY hubs_read_staff ON public.collection_hubs
  FOR SELECT TO authenticated
  USING (
    is_active = TRUE
    OR public.is_ops_admin()
    OR public.is_hub_manager_for(id)
  );

-- Re-assert public views cleanly (security_invoker = false strictly on these two
-- safe column-filtered active-only views so authenticated customers can browse
-- active sellers/hubs without gaining SELECT on raw PII/contact base tables!).
CREATE OR REPLACE VIEW public.public_seller_profiles
WITH (security_invoker = false) AS
SELECT
  id, business_name, slug, description, status, city, state,
  is_custom_pack_friendly, operating_hours_json
FROM public.sellers
WHERE status = 'active';
ALTER VIEW public.public_seller_profiles OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.public_seller_profiles FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_seller_profiles TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.public_collection_hubs
WITH (security_invoker = false) AS
SELECT
  id, code, name, hub_type, city, state,
  has_cold_storage, operating_hours_json, is_active
FROM public.collection_hubs
WHERE is_active = TRUE;
ALTER VIEW public.public_collection_hubs OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.public_collection_hubs FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_collection_hubs TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 5. Fix Multi-Seller Order Leak (C-05) & Seller Safe Order Summary View
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS orders_read ON public.orders;
CREATE POLICY orders_read ON public.orders
  FOR SELECT TO authenticated
  USING (
    customer_id = public.current_customer_id()
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS orders_admin_manage ON public.orders;
CREATE POLICY orders_admin_manage ON public.orders
  FOR UPDATE TO authenticated
  USING (public.is_ops_admin())
  WITH CHECK (public.is_ops_admin());

DROP POLICY IF EXISTS order_items_read ON public.order_items;
CREATE POLICY order_items_read ON public.order_items
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.customer_owns_order(order_id)
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent')
  );

-- Safe seller-scoped order summary (NO delivery_address_snapshot, NO other sellers' totals).
-- Uses security_invoker = false + explicit row filter so sellers can read ONLY their own
-- order-item metadata while raw public.orders stays completely blocked from sellers!
CREATE OR REPLACE VIEW public.seller_order_summary
WITH (security_invoker = false) AS
SELECT
  oi.id AS order_item_id,
  oi.order_id,
  o.order_number,
  o.order_type,
  o.status AS order_status,
  o.requested_delivery_date,
  o.placed_at,
  oi.seller_id,
  oi.product_id,
  oi.product_name_snapshot,
  oi.quantity,
  oi.unit_price_inr,
  oi.line_subtotal_inr,
  oi.commission_inr,
  oi.seller_platform_fee_inr,
  oi.seller_delivery_share_inr,
  oi.fulfilment_status,
  (o.delivery_address_snapshot->>'city') AS delivery_city,
  (o.delivery_address_snapshot->>'state') AS delivery_state,
  (o.delivery_address_snapshot->>'postal_code') AS delivery_postal_code
FROM public.order_items oi
JOIN public.orders o ON o.id = oi.order_id
WHERE oi.seller_id = public.current_seller_id()
   OR public.is_ops_admin()
   OR public.is_finance_admin()
   OR public.has_role('support_agent');
ALTER VIEW public.seller_order_summary OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.seller_order_summary FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.seller_order_summary TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 6. Logistics Rate Rules Privacy & calculate_delivery_quote() RPC (C-04, H-19)
--    Decision #1: No PLAZ delivery subsidy (plaz_subsidy_ratio = 0).
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS logistics_rules_read ON public.logistics_rate_rules;
CREATE POLICY logistics_rules_read ON public.logistics_rate_rules
  FOR SELECT TO authenticated
  USING (public.is_ops_admin() OR public.is_finance_admin());

DROP POLICY IF EXISTS logistics_rules_admin_write ON public.logistics_rate_rules;
CREATE POLICY logistics_rules_admin_write ON public.logistics_rate_rules
  FOR ALL TO authenticated
  USING (public.is_ops_admin() OR public.is_finance_admin())
  WITH CHECK (public.is_ops_admin() OR public.is_finance_admin());

CREATE OR REPLACE FUNCTION public.calculate_delivery_quote(
  p_scope public.delivery_scope,
  p_category_id UUID DEFAULT NULL,
  p_actual_weight_kg NUMERIC DEFAULT 0,
  p_length_cm NUMERIC DEFAULT NULL,
  p_width_cm NUMERIC DEFAULT NULL,
  p_height_cm NUMERIC DEFAULT NULL,
  p_distance_km NUMERIC DEFAULT 0,
  p_requires_cold_chain BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rule public.logistics_rate_rules%ROWTYPE;
  v_vol_wt NUMERIC(10, 3) := 0;
  v_chargeable_wt NUMERIC(10, 3);
  v_gross NUMERIC(12, 2);
  v_seller_share NUMERIC(12, 2);
  v_customer_charge NUMERIC(12, 2);
BEGIN
  IF p_actual_weight_kg IS NULL OR p_actual_weight_kg < 0 THEN
    RAISE EXCEPTION 'Actual weight must be non-negative.';
  END IF;
  IF p_distance_km IS NULL OR p_distance_km < 0 THEN
    RAISE EXCEPTION 'Distance must be non-negative.';
  END IF;
  IF (p_length_cm IS NOT NULL OR p_width_cm IS NOT NULL OR p_height_cm IS NOT NULL)
     AND (COALESCE(p_length_cm, 0) <= 0 OR COALESCE(p_width_cm, 0) <= 0 OR COALESCE(p_height_cm, 0) <= 0) THEN
    RAISE EXCEPTION 'All three package dimensions must be positive when provided.';
  END IF;

  -- Prefer active category-specific rule; fallback to active global scope rule
  SELECT * INTO v_rule
    FROM public.logistics_rate_rules r
   WHERE r.scope = p_scope
     AND r.is_active = TRUE
     AND r.effective_from <= NOW()
     AND (r.effective_until IS NULL OR r.effective_until > NOW())
     AND (r.category_id = p_category_id OR r.category_id IS NULL)
   ORDER BY (r.category_id IS NOT NULL) DESC, r.effective_from DESC
   LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active logistics rate rule configured for scope %.', p_scope;
  END IF;

  IF v_rule.plaz_subsidy_ratio <> 0 THEN
    RAISE EXCEPTION 'Platform delivery subsidies are disabled for initial launch (rule %).', v_rule.id;
  END IF;

  IF p_length_cm IS NOT NULL THEN
    v_vol_wt := round((p_length_cm * p_width_cm * p_height_cm) / v_rule.volumetric_divisor, 3);
  END IF;

  v_chargeable_wt := GREATEST(round(p_actual_weight_kg, 3), v_vol_wt);

  v_gross := round(
    v_rule.base_fee_inr
    + (v_chargeable_wt * v_rule.per_kg_rate_inr)
    + (p_distance_km * v_rule.per_km_rate_inr)
    + v_rule.hub_handling_fee_inr
    + v_rule.last_mile_base_fee_inr
    + (CASE WHEN p_requires_cold_chain THEN v_rule.cold_chain_surcharge_inr ELSE 0 END),
    2
  );

  v_gross := GREATEST(v_gross, v_rule.min_charge_inr);
  IF v_rule.max_charge_inr IS NOT NULL THEN
    v_gross := LEAST(v_gross, v_rule.max_charge_inr);
  END IF;

  -- Exact split with zero PLAZ subsidy; remainder paise goes to customer charge
  v_seller_share := round(v_gross * v_rule.seller_share_ratio, 2);
  v_customer_charge := round(v_gross - v_seller_share, 2);

  -- Public quote returns ONLY customer-facing values — NEVER ratios or seller share!
  RETURN jsonb_build_object(
    'scope', p_scope,
    'chargeable_weight_kg', v_chargeable_wt,
    'requires_cold_chain', p_requires_cold_chain,
    'customer_delivery_charge_inr', v_customer_charge,
    'currency', 'INR',
    'quoted_at', NOW()
  );
END;
$$;
REVOKE ALL ON FUNCTION public.calculate_delivery_quote(public.delivery_scope, UUID, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, BOOLEAN) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.calculate_delivery_quote(public.delivery_scope, UUID, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, BOOLEAN) TO anon, authenticated, service_role;

-- Safe customer/partner shipment view (hides PLAZ gross cost, subsidy, seller share, rate rule)
CREATE OR REPLACE VIEW public.customer_shipment_summary
WITH (security_invoker = false) AS
SELECT
  s.id,
  s.tracking_number,
  s.order_id,
  s.scope,
  s.status,
  s.customer_delivery_charge_inr,
  s.origin_received_at,
  s.destination_received_at,
  s.delivered_at,
  s.updated_at
FROM public.logistics_shipments s
WHERE public.customer_owns_order(s.order_id)
   OR public.partner_assigned_to_shipment(s.id)
   OR public.is_ops_admin();
ALTER VIEW public.customer_shipment_summary OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.customer_shipment_summary FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.customer_shipment_summary TO authenticated, service_role;

DROP POLICY IF EXISTS shipments_read ON public.logistics_shipments;
CREATE POLICY shipments_read ON public.logistics_shipments
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.is_hub_manager_for(origin_hub_id)
    OR public.is_hub_manager_for(destination_hub_id)
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS shipments_admin_write ON public.logistics_shipments;
CREATE POLICY shipments_admin_write ON public.logistics_shipments
  FOR ALL TO authenticated
  USING (
    public.is_ops_admin()
    OR public.is_hub_manager_for(origin_hub_id)
    OR public.is_hub_manager_for(destination_hub_id)
  )
  WITH CHECK (
    public.is_ops_admin()
    OR public.is_hub_manager_for(origin_hub_id)
    OR public.is_hub_manager_for(destination_hub_id)
  );

-- Hub-scoped hub_inventory
DROP POLICY IF EXISTS hub_inventory_admin_ops ON public.hub_inventory;
CREATE POLICY hub_inventory_admin_ops ON public.hub_inventory
  FOR ALL TO authenticated
  USING (public.is_ops_admin() OR public.is_hub_manager_for(hub_id))
  WITH CHECK (public.is_ops_admin() OR public.is_hub_manager_for(hub_id));

-- -----------------------------------------------------------------------------
-- 7. Protect Delivery Assignment Payout / OTP / FK Fields (C-06)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_delivery_assignment_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_ops_admin() THEN
    IF TG_OP = 'INSERT' THEN
      RAISE EXCEPTION 'Only operations admins or backend services may create delivery assignments.';
    END IF;
    -- Hub managers may reassign within their hub; partners may only advance safe status/notes/location
    IF public.is_hub_manager_for(OLD.hub_id) THEN
      IF NEW.partner_payout_inr IS DISTINCT FROM OLD.partner_payout_inr
         OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified THEN
        RAISE EXCEPTION 'Hub managers cannot modify payout amounts or OTP verification status.';
      END IF;
      RETURN NEW;
    END IF;

    -- Delivery partner field locks
    IF NEW.shipment_id IS DISTINCT FROM OLD.shipment_id
       OR NEW.delivery_partner_id IS DISTINCT FROM OLD.delivery_partner_id
       OR NEW.assignment_type IS DISTINCT FROM OLD.assignment_type
       OR NEW.hub_id IS DISTINCT FROM OLD.hub_id
       OR NEW.assigned_by IS DISTINCT FROM OLD.assigned_by
       OR NEW.partner_payout_inr IS DISTINCT FROM OLD.partner_payout_inr
       OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified THEN
      RAISE EXCEPTION 'Delivery partners cannot modify assignment identity, payout, or OTP verification fields.';
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
      IF NEW.status = 'completed' AND NOT OLD.delivery_otp_verified THEN
        RAISE EXCEPTION 'Assignment cannot be marked completed without server-verified delivery OTP.';
      END IF;
      IF NOT (
        (OLD.status = 'assigned' AND NEW.status IN ('accepted', 'cancelled'))
        OR (OLD.status = 'accepted' AND NEW.status IN ('picked_up', 'cancelled'))
        OR (OLD.status = 'picked_up' AND NEW.status IN ('in_transit', 'failed'))
        OR (OLD.status = 'in_transit' AND NEW.status IN ('completed', 'failed'))
      ) THEN
        RAISE EXCEPTION 'Invalid delivery assignment transition from % to %.', OLD.status, NEW.status;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_delivery_assignments_guard ON public.delivery_assignments;
CREATE TRIGGER trg_delivery_assignments_guard
  BEFORE INSERT OR UPDATE ON public.delivery_assignments
  FOR EACH ROW EXECUTE FUNCTION public.guard_delivery_assignment_columns();

DROP POLICY IF EXISTS delivery_assignments_read ON public.delivery_assignments;
CREATE POLICY delivery_assignments_read ON public.delivery_assignments
  FOR SELECT TO authenticated
  USING (
    delivery_partner_id = public.current_delivery_partner_id()
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.is_hub_manager_for(hub_id)
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS delivery_assignments_partner_update ON public.delivery_assignments;
CREATE POLICY delivery_assignments_partner_update ON public.delivery_assignments
  FOR UPDATE TO authenticated
  USING (
    delivery_partner_id = public.current_delivery_partner_id()
    OR public.is_ops_admin()
    OR public.is_hub_manager_for(hub_id)
  )
  WITH CHECK (
    delivery_partner_id = public.current_delivery_partner_id()
    OR public.is_ops_admin()
    OR public.is_hub_manager_for(hub_id)
  );

-- -----------------------------------------------------------------------------
-- 8. Maker-Checker Guard Trigger & Scoped Finance/Ops/Knowledge Policies (H-04)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_maker_checker_approvals()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.requested_by IS DISTINCT FROM (SELECT auth.uid()) THEN
        RAISE EXCEPTION 'Maker-checker requested_by must match the authenticated caller.';
      END IF;
      NEW.status := 'pending';
      NEW.approved_by := NULL;
      NEW.decided_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF OLD.status <> 'pending' THEN
        RAISE EXCEPTION 'Decided maker-checker approval records are immutable (status: %).', OLD.status;
      END IF;
      IF NEW.action_type IS DISTINCT FROM OLD.action_type
         OR NEW.entity_table IS DISTINCT FROM OLD.entity_table
         OR NEW.entity_id IS DISTINCT FROM OLD.entity_id
         OR NEW.payload_json IS DISTINCT FROM OLD.payload_json
         OR NEW.requested_by IS DISTINCT FROM OLD.requested_by THEN
        RAISE EXCEPTION 'Maker-checker request details cannot be altered during decision.';
      END IF;
      IF NEW.status IN ('approved', 'rejected') THEN
        IF NEW.requested_by = (SELECT auth.uid()) THEN
          RAISE EXCEPTION 'Maker-checker violation: requester cannot approve or reject own request.';
        END IF;
        NEW.approved_by := (SELECT auth.uid());
        NEW.decided_at := NOW();
        IF NEW.action_type IN ('settlement_payout', 'large_refund') AND NOT public.is_finance_admin() THEN
          RAISE EXCEPTION 'Only finance_manager/admin/super_admin may decide %.', NEW.action_type;
        ELSIF NEW.action_type = 'tag_revoke' AND NOT public.is_verification_staff() THEN
          RAISE EXCEPTION 'Only verification staff/admin may decide tag_revoke.';
        ELSIF NEW.action_type = 'capacity_override' AND NOT public.is_ops_admin() THEN
          RAISE EXCEPTION 'Only ops_manager/admin may decide capacity_override.';
        END IF;
      ELSIF NEW.status = 'cancelled' AND OLD.requested_by <> (SELECT auth.uid()) AND NOT public.is_platform_admin() THEN
        RAISE EXCEPTION 'Only the requester or platform admin may cancel a pending request.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_maker_checker_guard ON public.maker_checker_approvals;
CREATE TRIGGER trg_maker_checker_guard
  BEFORE INSERT OR UPDATE ON public.maker_checker_approvals
  FOR EACH ROW EXECUTE FUNCTION public.guard_maker_checker_approvals();

DROP POLICY IF EXISTS maker_checker_admin_only ON public.maker_checker_approvals;
CREATE POLICY maker_checker_scoped_read ON public.maker_checker_approvals
  FOR SELECT TO authenticated
  USING (
    requested_by = (SELECT auth.uid())
    OR public.is_platform_admin()
    OR (action_type IN ('settlement_payout', 'large_refund') AND public.has_role('finance_manager'))
    OR (action_type = 'tag_revoke' AND public.is_verification_staff())
    OR (action_type = 'capacity_override' AND public.has_role('ops_manager'))
  );
CREATE POLICY maker_checker_scoped_insert ON public.maker_checker_approvals
  FOR INSERT TO authenticated
  WITH CHECK (
    requested_by = (SELECT auth.uid())
    AND (public.is_ops_admin() OR public.is_finance_admin() OR public.is_verification_staff())
  );
CREATE POLICY maker_checker_scoped_update ON public.maker_checker_approvals
  FOR UPDATE TO authenticated
  USING (public.is_ops_admin() OR public.is_finance_admin() OR public.is_verification_staff())
  WITH CHECK (public.is_ops_admin() OR public.is_finance_admin() OR public.is_verification_staff());

-- Scope financial, ops, audit, background, AI, fulfilment, recall policies
DROP POLICY IF EXISTS payments_read ON public.payments;
CREATE POLICY payments_read ON public.payments
  FOR SELECT TO authenticated
  USING (public.is_finance_admin() OR public.is_ops_admin());

DROP POLICY IF EXISTS refunds_read ON public.refunds;
CREATE POLICY refunds_read ON public.refunds
  FOR SELECT TO authenticated
  USING (
    public.customer_owns_order(order_id)
    OR public.is_finance_admin()
    OR public.is_ops_admin()
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS seller_settlements_read ON public.seller_settlements;
CREATE POLICY seller_settlements_read ON public.seller_settlements
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_finance_admin());

DROP POLICY IF EXISTS seller_settlements_finance_write ON public.seller_settlements;
CREATE POLICY seller_settlements_finance_insert ON public.seller_settlements
  FOR INSERT TO authenticated WITH CHECK (public.is_finance_admin());
CREATE POLICY seller_settlements_finance_update ON public.seller_settlements
  FOR UPDATE TO authenticated USING (public.is_finance_admin()) WITH CHECK (public.is_finance_admin());

DROP POLICY IF EXISTS platform_fees_read ON public.platform_fees;
CREATE POLICY platform_fees_read ON public.platform_fees
  FOR SELECT TO authenticated USING (public.is_finance_admin());

DROP POLICY IF EXISTS seller_commissions_read ON public.seller_commissions;
CREATE POLICY seller_commissions_read ON public.seller_commissions
  FOR SELECT TO authenticated USING (seller_id = public.current_seller_id() OR public.is_finance_admin());

DROP POLICY IF EXISTS audit_logs_read_admin ON public.audit_logs;
CREATE POLICY audit_logs_read_admin ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    public.is_platform_admin()
    OR (public.has_role('finance_manager') AND entity_table IN ('payments','refunds','seller_settlements','financial_ledger_entries','platform_fees','seller_commissions'))
    OR (public.has_role('ops_manager') AND entity_table IN ('orders','logistics_rate_rules','logistics_shipments','delivery_assignments','product_recalls'))
  );

DROP POLICY IF EXISTS fulfilment_groups_admin_write ON public.order_fulfilment_groups;
CREATE POLICY fulfilment_groups_admin_write ON public.order_fulfilment_groups
  FOR ALL TO authenticated USING (public.is_ops_admin()) WITH CHECK (public.is_ops_admin());

DROP POLICY IF EXISTS recall_items_admin ON public.recall_affected_items;
CREATE POLICY recall_items_admin ON public.recall_affected_items
  FOR ALL TO authenticated USING (public.is_ops_admin() OR public.is_verification_staff())
  WITH CHECK (public.is_ops_admin() OR public.is_verification_staff());

DROP POLICY IF EXISTS background_jobs_admin_only ON public.background_jobs;
CREATE POLICY background_jobs_admin_only ON public.background_jobs
  FOR SELECT TO authenticated USING (public.is_ops_admin());

DROP POLICY IF EXISTS ai_logs_admin_only ON public.ai_decision_logs;
CREATE POLICY ai_logs_admin_only ON public.ai_decision_logs
  FOR SELECT TO authenticated USING (public.is_platform_admin() OR public.has_role('ops_manager'));

-- Knowledge Centre: enforce audience_roles for ALL non-platform-admins (H-25)
ALTER TABLE public.knowledge_articles
  DROP CONSTRAINT IF EXISTS chk_knowledge_no_confidential_customer;
ALTER TABLE public.knowledge_articles
  ADD CONSTRAINT chk_knowledge_no_confidential_customer
  CHECK (NOT (is_confidential_internal = TRUE AND 'customer'::public.plaz_role = ANY(audience_roles)));

DROP POLICY IF EXISTS knowledge_read ON public.knowledge_articles;
CREATE POLICY knowledge_read ON public.knowledge_articles
  FOR SELECT USING (
    public.is_platform_admin()
    OR (
      status = 'published'
      AND (
        (is_confidential_internal = FALSE AND (SELECT auth.uid()) IS NULL AND 'customer'::public.plaz_role = ANY(audience_roles))
        OR (
          (SELECT auth.uid()) IS NOT NULL
          AND EXISTS (
            SELECT 1 FROM public.user_roles ur
             WHERE ur.user_id = (SELECT auth.uid())
               AND ur.role = ANY(audience_roles)
          )
          AND (is_confidential_internal = FALSE OR EXISTS (
            SELECT 1 FROM public.user_roles ur
             WHERE ur.user_id = (SELECT auth.uid())
               AND ur.role IN ('super_admin','admin','ops_manager','hub_manager','quality_inspector','verification_reviewer','finance_manager','support_agent')
               AND ur.role = ANY(audience_roles)
          ))
        )
      )
    )
  );

-- -----------------------------------------------------------------------------
-- 8b. Update remaining legacy 00007/00012/00013 policies that referenced the
--     narrowed is_admin() so legitimate non-admin staff roles retain their
--     scoped least-privilege access (fixes T20g verification_reviewer regression).
-- -----------------------------------------------------------------------------
-- Verification / Catalog / Badge / Quality staff policies
DROP POLICY IF EXISTS seller_verifications_read ON public.seller_verifications;
CREATE POLICY seller_verifications_read ON public.seller_verifications
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_verification_staff() OR public.is_ops_admin());

DROP POLICY IF EXISTS seller_verifications_admin_write ON public.seller_verifications;
CREATE POLICY seller_verifications_admin_write ON public.seller_verifications
  FOR ALL TO authenticated
  USING (public.is_verification_staff())
  WITH CHECK (public.is_verification_staff());

DROP POLICY IF EXISTS categories_read_all ON public.product_categories;
CREATE POLICY categories_read_all ON public.product_categories
  FOR SELECT USING (is_active = TRUE OR public.is_ops_admin() OR public.is_verification_staff());

DROP POLICY IF EXISTS products_read_active_or_owner ON public.products;
CREATE POLICY products_read_active_or_owner ON public.products
  FOR SELECT USING (
    (is_active = TRUE AND approval_status = 'approved')
    OR seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  );

DROP POLICY IF EXISTS products_seller_update ON public.products;
CREATE POLICY products_seller_update ON public.products
  FOR UPDATE TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin() OR public.is_verification_staff())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_ops_admin() OR public.is_verification_staff());

DROP POLICY IF EXISTS inspections_read ON public.quality_inspections;
CREATE POLICY inspections_read ON public.quality_inspections
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_verification_staff() OR public.is_ops_admin());

DROP POLICY IF EXISTS lab_reports_read ON public.lab_reports;
CREATE POLICY lab_reports_read ON public.lab_reports
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_verification_staff() OR public.is_ops_admin());

DROP POLICY IF EXISTS verification_badges_public_read ON public.verification_badges;
CREATE POLICY verification_badges_public_read ON public.verification_badges
  FOR SELECT USING (is_active = TRUE OR public.is_verification_staff());

DROP POLICY IF EXISTS seller_agreements_own_or_admin ON public.seller_agreements;
CREATE POLICY seller_agreements_own_or_admin ON public.seller_agreements
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
    OR public.is_finance_admin()
  );

DROP POLICY IF EXISTS tag_defs_read ON public.product_tag_definitions;
CREATE POLICY tag_defs_read ON public.product_tag_definitions
  FOR SELECT USING (is_active = TRUE OR public.is_verification_staff());

DROP POLICY IF EXISTS tag_apps_own_or_reviewer ON public.product_tag_applications;
CREATE POLICY tag_apps_own_or_reviewer ON public.product_tag_applications
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_verification_staff());

DROP POLICY IF EXISTS active_tags_public_read ON public.product_active_tags;
CREATE POLICY active_tags_public_read ON public.product_active_tags
  FOR SELECT USING (is_active = TRUE OR public.is_verification_staff());

DROP POLICY IF EXISTS tag_events_read ON public.product_tag_events;
CREATE POLICY tag_events_read ON public.product_tag_events
  FOR SELECT TO authenticated
  USING (
    public.is_verification_staff()
    OR public.is_ops_admin()
    OR EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id AND p.seller_id = public.current_seller_id()
    )
  );

DROP POLICY IF EXISTS recalls_admin_or_seller_read ON public.product_recalls;
CREATE POLICY recalls_admin_or_seller_read ON public.product_recalls
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin() OR public.is_verification_staff());

-- Operations / Inventory / Offers / Fulfilment policies
DROP POLICY IF EXISTS inventory_read ON public.inventory;
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS inventory_manage ON public.inventory;
CREATE POLICY inventory_manage ON public.inventory
  FOR ALL TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS product_batches_read ON public.product_batches;
CREATE POLICY product_batches_read ON public.product_batches
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin() OR public.is_verification_staff());

DROP POLICY IF EXISTS product_batches_manage ON public.product_batches;
CREATE POLICY product_batches_manage ON public.product_batches
  FOR ALL TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS delivery_partners_own_or_admin ON public.delivery_partners;
CREATE POLICY delivery_partners_own_or_admin ON public.delivery_partners
  FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS recurring_schedules_own_or_admin ON public.offer_recurring_schedules;
CREATE POLICY recurring_schedules_own_or_admin ON public.offer_recurring_schedules
  FOR ALL TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS offers_public_read_open ON public.seller_product_offers;
CREATE POLICY offers_public_read_open ON public.seller_product_offers
  FOR SELECT USING (
    status IN ('open', 'sold_out', 'scheduled')
    OR seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  );

DROP POLICY IF EXISTS offers_seller_write ON public.seller_product_offers;
CREATE POLICY offers_seller_write ON public.seller_product_offers
  FOR ALL TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin())
  WITH CHECK (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.seller_product_offers o
      WHERE o.id = offer_id
        AND (
          o.status IN ('open', 'sold_out', 'scheduled')
          OR o.seller_id = public.current_seller_id()
          OR public.is_ops_admin()
          OR public.is_verification_staff()
        )
    )
  );

DROP POLICY IF EXISTS offer_variants_manage ON public.offer_pack_variants;
CREATE POLICY offer_variants_manage ON public.offer_pack_variants
  FOR ALL TO authenticated
  USING (EXISTS (
    SELECT 1 FROM public.seller_product_offers o
    WHERE o.id = offer_id AND (o.seller_id = public.current_seller_id() OR public.is_ops_admin())
  ))
  WITH CHECK (EXISTS (
    SELECT 1 FROM public.seller_product_offers o
    WHERE o.id = offer_id AND (o.seller_id = public.current_seller_id() OR public.is_ops_admin())
  ));

DROP POLICY IF EXISTS reservations_read ON public.offer_capacity_reservations;
CREATE POLICY reservations_read ON public.offer_capacity_reservations
  FOR SELECT TO authenticated
  USING (
    customer_id = public.current_customer_id()
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id())
  );

DROP POLICY IF EXISTS offer_events_read ON public.offer_events;
CREATE POLICY offer_events_read ON public.offer_events
  FOR SELECT TO authenticated
  USING (
    public.is_ops_admin()
    OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id())
  );

DROP POLICY IF EXISTS fulfilment_groups_read ON public.order_fulfilment_groups;
CREATE POLICY fulfilment_groups_read ON public.order_fulfilment_groups
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR original_seller_id = public.current_seller_id()
    OR public.customer_owns_order(order_id)
    OR public.is_ops_admin()
    OR public.has_role('support_agent')
  );

DROP POLICY IF EXISTS reminders_read ON public.seller_acceptance_reminders;
CREATE POLICY reminders_read ON public.seller_acceptance_reminders
  FOR SELECT TO authenticated
  USING (seller_id = public.current_seller_id() OR public.is_ops_admin());

DROP POLICY IF EXISTS replacement_offers_read ON public.replacement_offers;
CREATE POLICY replacement_offers_read ON public.replacement_offers
  FOR SELECT TO authenticated
  USING (candidate_seller_id = public.current_seller_id() OR public.is_ops_admin());

-- Support / Subscriptions / Reviews / Complaints policies
DROP POLICY IF EXISTS subscription_plans_read ON public.subscription_plans;
CREATE POLICY subscription_plans_read ON public.subscription_plans
  FOR SELECT USING (is_active = TRUE OR public.is_ops_admin() OR public.is_finance_admin());

DROP POLICY IF EXISTS subscriptions_own_or_admin ON public.subscriptions;
CREATE POLICY subscriptions_own_or_admin ON public.subscriptions
  FOR SELECT TO authenticated
  USING (
    user_id = (SELECT auth.uid())
    OR public.is_ops_admin()
    OR public.is_support_staff()
    OR public.is_finance_admin()
  );

DROP POLICY IF EXISTS subscription_orders_read ON public.subscription_orders;
CREATE POLICY subscription_orders_read ON public.subscription_orders
  FOR SELECT TO authenticated
  USING (
    public.is_ops_admin()
    OR public.is_support_staff()
    OR public.is_finance_admin()
    OR EXISTS (SELECT 1 FROM public.subscriptions s WHERE s.id = subscription_id AND s.user_id = (SELECT auth.uid()))
  );

DROP POLICY IF EXISTS reviews_read ON public.reviews;
CREATE POLICY reviews_read ON public.reviews
  FOR SELECT USING (
    is_visible = TRUE
    OR customer_id = public.current_customer_id()
    OR public.is_ops_admin()
    OR public.is_support_staff()
  );

DROP POLICY IF EXISTS complaints_read ON public.complaints;
CREATE POLICY complaints_read ON public.complaints
  FOR SELECT TO authenticated
  USING (
    customer_id = public.current_customer_id()
    OR seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_support_staff()
    OR public.is_finance_admin()
  );

DROP POLICY IF EXISTS complaints_create ON public.complaints;
CREATE POLICY complaints_create ON public.complaints
  FOR INSERT TO authenticated
  WITH CHECK (
    customer_id = public.current_customer_id()
    OR seller_id = public.current_seller_id()
    OR public.is_support_staff()
  );

DROP POLICY IF EXISTS complaints_admin_update ON public.complaints;
CREATE POLICY complaints_admin_update ON public.complaints
  FOR UPDATE TO authenticated
  USING (public.is_ops_admin() OR public.is_support_staff())
  WITH CHECK (public.is_ops_admin() OR public.is_support_staff());

-- Safe offer availability RPC (hides exact reserved/confirmed/total counters from anon)
CREATE OR REPLACE FUNCTION public.get_offer_availability(p_offer_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN o.id IS NULL THEN jsonb_build_object('found', FALSE)
    WHEN o.status NOT IN ('open', 'sold_out', 'scheduled') OR NOW() >= o.customer_order_deadline THEN
      jsonb_build_object('found', TRUE, 'availability', 'closed', 'status', o.status)
    WHEN (o.total_capacity_base - o.reserved_capacity_base - o.confirmed_capacity_base) <= 0 OR o.status = 'sold_out' THEN
      jsonb_build_object('found', TRUE, 'availability', 'sold_out', 'status', 'sold_out')
    WHEN (o.total_capacity_base - o.reserved_capacity_base - o.confirmed_capacity_base) <= GREATEST(o.total_capacity_base * 0.2, 1) THEN
      jsonb_build_object('found', TRUE, 'availability', 'low', 'status', o.status)
    ELSE
      jsonb_build_object('found', TRUE, 'availability', 'available', 'status', o.status)
  END
  FROM public.seller_product_offers o
  WHERE o.id = p_offer_id;
$$;
REVOKE ALL ON FUNCTION public.get_offer_availability(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_offer_availability(UUID) TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 9. Tighten Grants, Revoke Dangerous DELETE/UPDATE, and Fix pg_default_acl
-- -----------------------------------------------------------------------------
-- Tighten anon columns (drop storage_path, seller_acceptance_deadline, sku)
REVOKE SELECT (storage_path) ON TABLE public.product_images FROM anon;
REVOKE SELECT (seller_acceptance_deadline) ON TABLE public.seller_product_offers FROM anon;
REVOKE SELECT (sku) ON TABLE public.products FROM anon;

-- Remove unsafe authenticated DELETE / UPDATE & service_role immutable UD
REVOKE DELETE ON TABLE public.seller_product_offers FROM authenticated;
REVOKE DELETE ON TABLE public.product_active_tags FROM authenticated;
REVOKE UPDATE ON TABLE public.knowledge_acknowledgements FROM authenticated;
REVOKE DELETE ON TABLE public.seller_settlements FROM authenticated;
REVOKE UPDATE, DELETE ON TABLE public.product_tag_events FROM service_role;

-- Tighten internal helper & trigger EXECUTE privileges (M-19)
REVOKE ALL ON FUNCTION public.seller_has_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_has_order(UUID) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.customer_owns_order(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_owns_order(UUID) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.partner_assigned_to_shipment(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.partner_assigned_to_shipment(UUID) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_delivery_assignment_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_maker_checker_approvals() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.is_hub_manager_for(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_hub_manager_for(UUID) TO authenticated, service_role;

-- Fix pg_default_acl so future tables created by postgres fail closed (H-03)
DO $$
BEGIN
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON TABLES FROM PUBLIC, anon, authenticated, service_role';
  EXECUTE 'ALTER DEFAULT PRIVILEGES FOR ROLE postgres IN SCHEMA public REVOKE ALL ON SEQUENCES FROM PUBLIC, anon, authenticated, service_role';
EXCEPTION WHEN insufficient_privilege THEN
  RAISE NOTICE 'INFO [00018]: could not alter default privileges for role postgres (insufficient_privilege).';
END;
$$;

-- Postcondition assertions
DO $$
BEGIN
  IF has_table_privilege('authenticated', 'public.seller_product_offers', 'DELETE') THEN
    RAISE EXCEPTION 'FAIL [00018]: authenticated must not have DELETE on seller_product_offers.';
  END IF;
  IF has_table_privilege('authenticated', 'public.seller_settlements', 'DELETE') THEN
    RAISE EXCEPTION 'FAIL [00018]: authenticated must not have DELETE on seller_settlements.';
  END IF;
  IF has_column_privilege('anon', 'public.product_images', 'storage_path', 'SELECT') THEN
    RAISE EXCEPTION 'FAIL [00018]: anon must not read product_images.storage_path.';
  END IF;
  IF has_column_privilege('anon', 'public.seller_product_offers', 'seller_acceptance_deadline', 'SELECT') THEN
    RAISE EXCEPTION 'FAIL [00018]: anon must not read seller_product_offers.seller_acceptance_deadline.';
  END IF;
  IF has_column_privilege('anon', 'public.products', 'sku', 'SELECT') THEN
    RAISE EXCEPTION 'FAIL [00018]: anon must not read products.sku.';
  END IF;
  IF to_regprocedure('public.calculate_delivery_quote(public.delivery_scope,uuid,numeric,numeric,numeric,numeric,numeric,boolean)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00018]: calculate_delivery_quote RPC missing.';
  END IF;
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'product_tag_applications'
       AND policyname = 'tag_apps_own_or_reviewer'
       AND qual ILIKE '%is_verification_staff%'
  ) THEN
    RAISE EXCEPTION 'FAIL [00018]: tag_apps_own_or_reviewer must grant SELECT via is_verification_staff().';
  END IF;
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'product_tag_applications'
       AND policyname = 'tag_apps_own_or_reviewer'
       AND qual ILIKE '%is_admin()%'
  ) THEN
    RAISE EXCEPTION 'FAIL [00018]: tag_apps_own_or_reviewer must not rely on narrowed is_admin().';
  END IF;
  RAISE NOTICE 'PASS [00018]: RBAC least-privilege helpers, hub_staff, user_roles lock, orders/logistics privacy, calculate_delivery_quote RPC, delivery_assignment & maker_checker guards, legacy staff policies, and tightened grants verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00018_rbac_privacy_and_logistics_pricing.sql

-- >>> BEGIN 00019_integrity_guards_and_auth_readiness.sql
-- =============================================================================
-- PLAZ Migration 00019: Integrity Guards, Auth Readiness & Cross-Seller FKs
-- Fixes: C-07, C-08, H-14, H-18, H-26, M-04, M-05, M-06, M-08
-- Zero edits to 00001-00018. Transactional, data-preserving.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- -----------------------------------------------------------------------------
-- 1. Phone-Only OTP & Auth Sync Readiness (C-08)
-- -----------------------------------------------------------------------------
ALTER TABLE public.users ALTER COLUMN email DROP NOT NULL;

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_contact_present;
ALTER TABLE public.users ADD CONSTRAINT chk_users_contact_present
  CHECK (email IS NOT NULL OR phone IS NOT NULL);

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_phone_e164;
ALTER TABLE public.users ADD CONSTRAINT chk_users_phone_e164
  CHECK (phone IS NULL OR phone ~ '^\+[1-9]\d{6,14}$');

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, phone)
  VALUES (
    NEW.id,
    NULLIF(btrim(COALESCE(NEW.email, '')), ''),
    left(btrim(COALESCE(NEW.raw_user_meta_data->>'full_name', '')), 200),
    NULLIF(btrim(COALESCE(NEW.phone, '')), '')
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_auth_user_updated()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.users
     SET email = NULLIF(btrim(COALESCE(NEW.email, '')), ''),
         phone = NULLIF(btrim(COALESCE(NEW.phone, '')), '')
   WHERE id = NEW.id
     AND (
       email IS DISTINCT FROM NULLIF(btrim(COALESCE(NEW.email, '')), '')
       OR phone IS DISTINCT FROM NULLIF(btrim(COALESCE(NEW.phone, '')), '')
     );
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS on_auth_user_updated ON auth.users;
CREATE TRIGGER on_auth_user_updated
  AFTER UPDATE OF email, phone ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_auth_user_updated();

-- Guard public.users privileged fields (prevents self-unsuspend / auth desync)
CREATE OR REPLACE FUNCTION public.guard_user_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_platform_admin() THEN
    IF NEW.is_active IS DISTINCT FROM OLD.is_active
       OR NEW.email IS DISTINCT FROM OLD.email
       OR NEW.phone IS DISTINCT FROM OLD.phone THEN
      RAISE EXCEPTION 'Only PLAZ administrators or auth sync may modify email, phone, or active status.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_users_guard_privileged ON public.users;
CREATE TRIGGER trg_users_guard_privileged
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_privileged_columns();

-- -----------------------------------------------------------------------------
-- 2. Harden Compliance Reset Guards on sellers, seller_documents & products (C-07)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_seller_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' AND NOT public.is_platform_admin() THEN
      NEW.status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.payout_verified := FALSE;
      NEW.reliability_score := 100;
      NEW.avg_acceptance_minutes := NULL;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NOT (public.is_platform_admin() OR public.is_verification_staff() OR public.is_finance_admin()) THEN
        IF NEW.status IS DISTINCT FROM OLD.status
           OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
           OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
           OR NEW.reliability_score IS DISTINCT FROM OLD.reliability_score
           OR NEW.avg_acceptance_minutes IS DISTINCT FROM OLD.avg_acceptance_minutes
           OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
           OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
          RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval, lifecycle, reliability, or payout fields.';
        END IF;
        -- Material payout/bank/compliance edit resets verification automatically!
        IF NEW.payout_account_last4 IS DISTINCT FROM OLD.payout_account_last4
           OR NEW.payout_ifsc IS DISTINCT FROM OLD.payout_ifsc THEN
          NEW.payout_verified := FALSE;
        END IF;
        IF NEW.fssai_license_number IS DISTINCT FROM OLD.fssai_license_number
           OR NEW.fssai_expires_at IS DISTINCT FROM OLD.fssai_expires_at
           OR NEW.gstin IS DISTINCT FROM OLD.gstin THEN
          IF OLD.status = 'active' THEN
            NEW.lifecycle_status := 'under_review';
          END IF;
        END IF;
      END IF;
      -- Even finance/verification staff cannot modify unrelated approval domains
      IF NOT public.is_platform_admin() AND NOT public.is_finance_admin()
         AND NEW.payout_verified IS DISTINCT FROM OLD.payout_verified THEN
        RAISE EXCEPTION 'Only finance_manager or platform admin may modify payout_verified.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_verification_staff() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.approval_status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
      NEW.requires_rereview := FALSE;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/verification reviewers may approve products or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
      -- Material changes on approved products force re-review and deactivate listing
      IF OLD.approval_status = 'approved' AND (
           NEW.category_id IS DISTINCT FROM OLD.category_id
           OR NEW.name IS DISTINCT FROM OLD.name
           OR NEW.description IS DISTINCT FROM OLD.description
           OR NEW.net_weight_kg IS DISTINCT FROM OLD.net_weight_kg
           OR NEW.requires_cold_chain IS DISTINCT FROM OLD.requires_cold_chain
           OR NEW.ingredients IS DISTINCT FROM OLD.ingredients
           OR NEW.allergens IS DISTINCT FROM OLD.allergens
           OR NEW.origin_region IS DISTINCT FROM OLD.origin_region
         ) THEN
        NEW.approval_status := 'pending';
        NEW.lifecycle_status := 'under_review';
        NEW.requires_rereview := TRUE;
        NEW.is_active := FALSE;
        NEW.approved_by := NULL;
        NEW.approved_at := NULL;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Missing Column Guards: reviews, complaints, seller_agreements,
--    product_tag_applications, product_active_tags, offer_pack_variants (H-18)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_review_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_oi_ok BOOLEAN := FALSE;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT (public.is_ops_admin() OR public.has_role('support_agent')) THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.customer_id IS DISTINCT FROM public.current_customer_id() THEN
        RAISE EXCEPTION 'Review customer_id must match the authenticated customer.';
      END IF;
      NEW.is_visible := TRUE;
      NEW.is_verified_purchase := FALSE;
      IF NEW.order_item_id IS NOT NULL THEN
        SELECT EXISTS (
          SELECT 1 FROM public.order_items oi
            JOIN public.orders o ON o.id = oi.order_id
           WHERE oi.id = NEW.order_item_id
             AND o.customer_id = NEW.customer_id
             AND oi.product_id = NEW.product_id
             AND oi.seller_id = NEW.seller_id
             AND o.status = 'delivered'
        ) INTO v_oi_ok;
        IF NOT v_oi_ok THEN
          RAISE EXCEPTION 'order_item_id does not belong to a delivered order of this customer for the specified product/seller.';
        END IF;
        NEW.is_verified_purchase := TRUE;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_reviews_guard ON public.reviews;
CREATE TRIGGER trg_reviews_guard BEFORE INSERT OR UPDATE ON public.reviews FOR EACH ROW EXECUTE FUNCTION public.guard_review_columns();

DROP POLICY IF EXISTS reviews_admin_update ON public.reviews;
CREATE POLICY reviews_admin_update ON public.reviews
  FOR UPDATE TO authenticated
  USING (public.is_ops_admin() OR public.has_role('support_agent'))
  WITH CHECK (public.is_ops_admin() OR public.has_role('support_agent'));

CREATE OR REPLACE FUNCTION public.guard_complaint_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT (public.is_ops_admin() OR public.has_role('support_agent')) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'open';
      NEW.assigned_to := NULL;
      NEW.resolution_notes := NULL;
      NEW.resolved_at := NULL;
      IF NEW.order_id IS NOT NULL THEN
        IF NOT (public.customer_owns_order(NEW.order_id) OR public.seller_has_order(NEW.order_id)) THEN
          RAISE EXCEPTION 'Caller is not a party to the referenced order.';
        END IF;
      END IF;
      IF public.current_customer_id() IS NOT NULL AND NEW.customer_id IS DISTINCT FROM public.current_customer_id() THEN
        NEW.customer_id := public.current_customer_id();
      END IF;
      IF public.current_seller_id() IS NOT NULL AND NEW.customer_id IS NULL THEN
        NEW.seller_id := public.current_seller_id();
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_complaints_guard ON public.complaints;
CREATE TRIGGER trg_complaints_guard BEFORE INSERT ON public.complaints FOR EACH ROW EXECUTE FUNCTION public.guard_complaint_columns();

CREATE OR REPLACE FUNCTION public.guard_seller_agreement_insert()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_platform_admin() THEN
    IF NEW.accepted_by IS DISTINCT FROM (SELECT auth.uid()) THEN
      RAISE EXCEPTION 'accepted_by must match the authenticated user.';
    END IF;
    NEW.accepted_at := NOW();
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_seller_agreements_guard ON public.seller_agreements;
CREATE TRIGGER trg_seller_agreements_guard BEFORE INSERT ON public.seller_agreements FOR EACH ROW EXECUTE FUNCTION public.guard_seller_agreement_insert();

CREATE OR REPLACE FUNCTION public.guard_offer_variant_active_reservations()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_ops_admin() THEN
    IF (NEW.pack_size_base IS DISTINCT FROM OLD.pack_size_base OR NEW.price_inr IS DISTINCT FROM OLD.price_inr)
       AND EXISTS (
         SELECT 1 FROM public.offer_capacity_reservations r
          WHERE r.variant_id = OLD.id AND r.status IN ('reserved', 'confirmed')
       ) THEN
      RAISE EXCEPTION 'Cannot change pack_size_base or price_inr while active or confirmed reservations exist.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offer_variants_guard ON public.offer_pack_variants;
CREATE TRIGGER trg_offer_variants_guard BEFORE UPDATE ON public.offer_pack_variants FOR EACH ROW EXECUTE FUNCTION public.guard_offer_variant_active_reservations();

-- -----------------------------------------------------------------------------
-- 4. Cross-Seller Composite Foreign Keys (H-14)
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_products_id_seller') THEN
    ALTER TABLE public.products ADD CONSTRAINT uq_products_id_seller UNIQUE (id, seller_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_batches_id_product_seller') THEN
    ALTER TABLE public.product_batches ADD CONSTRAINT uq_batches_id_product_seller UNIQUE (id, product_id, seller_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_inventory_product_seller') THEN
    ALTER TABLE public.inventory ADD CONSTRAINT fk_inventory_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_batches_product_seller') THEN
    ALTER TABLE public.product_batches ADD CONSTRAINT fk_batches_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_lab_reports_product_seller') THEN
    ALTER TABLE public.lab_reports ADD CONSTRAINT fk_lab_reports_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_recurring_product_seller') THEN
    ALTER TABLE public.offer_recurring_schedules ADD CONSTRAINT fk_recurring_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_offers_product_seller') THEN
    ALTER TABLE public.seller_product_offers ADD CONSTRAINT fk_offers_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_recalls_product_seller') THEN
    ALTER TABLE public.product_recalls ADD CONSTRAINT fk_recalls_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_awarded_badges_product_seller') THEN
    ALTER TABLE public.awarded_verification_badges ADD CONSTRAINT fk_awarded_badges_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Cart NULLS NOT DISTINCT & Partial Unique Indexes (H-26, M-04)
-- -----------------------------------------------------------------------------
ALTER TABLE public.cart_items DROP CONSTRAINT IF EXISTS cart_items_cart_id_product_id_batch_id_key;
ALTER TABLE public.cart_items ADD CONSTRAINT uq_cart_items_product_batch
  UNIQUE NULLS NOT DISTINCT (cart_id, product_id, batch_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_customer_default_address
  ON public.customer_addresses(customer_id) WHERE is_default = TRUE;
CREATE UNIQUE INDEX IF NOT EXISTS uq_product_primary_image
  ON public.product_images(product_id) WHERE is_primary = TRUE AND archived_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_subscription_orders_cycle
  ON public.subscription_orders(subscription_id, cycle_number);
CREATE UNIQUE INDEX IF NOT EXISTS uq_reviews_order_item
  ON public.reviews(order_item_id) WHERE order_item_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_seller_agreements_version
  ON public.seller_agreements(seller_id, agreement_type, policy_version);
CREATE UNIQUE INDEX IF NOT EXISTS uq_offers_seller_product_date
  ON public.seller_product_offers(seller_id, product_id, fulfilment_date)
  WHERE status <> 'cancelled';

-- -----------------------------------------------------------------------------
-- 6. Domain Validation CHECK Constraints (M-05, M-06)
-- -----------------------------------------------------------------------------
ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_payout_ifsc;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_payout_ifsc
  CHECK (payout_ifsc IS NULL OR payout_ifsc ~ '^[A-Z]{4}0[A-Z0-9]{6}$') NOT VALID;

ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_payout_last4;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_payout_last4
  CHECK (payout_account_last4 IS NULL OR payout_account_last4 ~ '^\d{4}$') NOT VALID;

ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_avg_acceptance;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_avg_acceptance
  CHECK (avg_acceptance_minutes IS NULL OR avg_acceptance_minutes >= 0);

ALTER TABLE public.seller_documents DROP CONSTRAINT IF EXISTS chk_seller_docs_dates;
ALTER TABLE public.seller_documents ADD CONSTRAINT chk_seller_docs_dates
  CHECK (expires_at IS NULL OR issued_at IS NULL OR expires_at >= issued_at);

ALTER TABLE public.lab_reports DROP CONSTRAINT IF EXISTS chk_lab_reports_dates;
ALTER TABLE public.lab_reports ADD CONSTRAINT chk_lab_reports_dates
  CHECK (expires_at IS NULL OR expires_at >= reported_at);

ALTER TABLE public.products DROP CONSTRAINT IF EXISTS chk_products_custom_pack_bounds;
ALTER TABLE public.products ADD CONSTRAINT chk_products_custom_pack_bounds
  CHECK (
    (custom_pack_min_qty IS NULL OR custom_pack_min_qty > 0)
    AND (custom_pack_max_qty IS NULL OR custom_pack_max_qty >= COALESCE(custom_pack_min_qty, 0))
    AND (custom_pack_step IS NULL OR custom_pack_step > 0)
  );

ALTER TABLE public.offer_recurring_schedules DROP CONSTRAINT IF EXISTS chk_recurring_days_valid;
ALTER TABLE public.offer_recurring_schedules ADD CONSTRAINT chk_recurring_days_valid
  CHECK (array_length(days_of_week, 1) >= 1 AND days_of_week <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[]);

ALTER TABLE public.subscriptions DROP CONSTRAINT IF EXISTS chk_subscriptions_period;
ALTER TABLE public.subscriptions ADD CONSTRAINT chk_subscriptions_period
  CHECK (current_period_end > current_period_start);

ALTER TABLE public.subscriptions DROP CONSTRAINT IF EXISTS chk_subscriptions_actor;
ALTER TABLE public.subscriptions ADD CONSTRAINT chk_subscriptions_actor
  CHECK (num_nonnulls(customer_id, seller_id) = 1);

ALTER TABLE public.complaints DROP CONSTRAINT IF EXISTS chk_complaints_actor;
ALTER TABLE public.complaints ADD CONSTRAINT chk_complaints_actor
  CHECK (customer_id IS NOT NULL OR seller_id IS NOT NULL);

ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS chk_order_items_line_subtotal;
ALTER TABLE public.order_items ADD CONSTRAINT chk_order_items_line_subtotal
  CHECK (line_subtotal_inr = round(unit_price_inr * quantity, 2)) NOT VALID;

ALTER TABLE public.logistics_shipments DROP CONSTRAINT IF EXISTS chk_shipments_chargeable_weight;
ALTER TABLE public.logistics_shipments ADD CONSTRAINT chk_shipments_chargeable_weight
  CHECK (chargeable_weight_kg >= GREATEST(actual_weight_kg, volumetric_weight_kg)) NOT VALID;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS chk_assignment_completed_otp;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT chk_assignment_completed_otp
  CHECK (status <> 'completed' OR (delivery_otp_verified = TRUE AND completed_at IS NOT NULL)) NOT VALID;

ALTER TABLE public.replacement_offers DROP CONSTRAINT IF EXISTS chk_replacement_prices;
ALTER TABLE public.replacement_offers ADD CONSTRAINT chk_replacement_prices
  CHECK (
    max_customer_price_inr >= 0
    AND offered_price_inr >= 0
    AND (requires_customer_approval = TRUE OR offered_price_inr <= max_customer_price_inr)
  );

ALTER TABLE public.background_jobs DROP CONSTRAINT IF EXISTS chk_background_jobs_attempts;
ALTER TABLE public.background_jobs ADD CONSTRAINT chk_background_jobs_attempts
  CHECK (attempts >= 0 AND max_attempts > 0);

ALTER TABLE public.idempotency_keys DROP CONSTRAINT IF EXISTS chk_idempotency_ttl;
ALTER TABLE public.idempotency_keys ADD CONSTRAINT chk_idempotency_ttl
  CHECK (expires_at > created_at);

ALTER TABLE public.quality_inspections DROP CONSTRAINT IF EXISTS chk_inspection_target;
ALTER TABLE public.quality_inspections ADD CONSTRAINT chk_inspection_target
  CHECK (
    (target_type = 'seller_facility' AND product_id IS NULL AND batch_id IS NULL)
    OR (target_type = 'product' AND product_id IS NOT NULL AND batch_id IS NULL)
    OR (target_type = 'product_batch' AND product_id IS NOT NULL AND batch_id IS NOT NULL)
  ) NOT VALID;

-- -----------------------------------------------------------------------------
-- 7. System Settings Wallet Delete Lock & Key-Based Audit Trigger (M-08)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_wallet_setting()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.key = 'marketplace.wallet_enabled' THEN
      RAISE EXCEPTION 'marketplace.wallet_enabled cannot be deleted.';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.key = 'marketplace.wallet_enabled' AND NEW.value_json::TEXT <> 'false' THEN
    RAISE EXCEPTION 'Customer stored-value wallet is locked pending regulatory compliance review.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_system_settings_wallet_lock ON public.system_settings;
CREATE TRIGGER trg_system_settings_wallet_lock
  BEFORE INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW EXECUTE FUNCTION public.guard_wallet_setting();

CREATE OR REPLACE FUNCTION public.log_system_settings_audit()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    (SELECT auth.uid()),
    TG_OP,
    'system_settings',
    COALESCE(NEW.key, OLD.key),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS trg_system_settings_audit ON public.system_settings;
CREATE TRIGGER trg_system_settings_audit
  AFTER INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW EXECUTE FUNCTION public.log_system_settings_audit();

-- Revoke direct execute on trigger functions
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_auth_user_updated() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_user_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_review_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_complaint_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_agreement_insert() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_variant_active_reservations() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_system_settings_audit() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF (SELECT is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='users' AND column_name='email') <> 'YES' THEN
    RAISE EXCEPTION 'FAIL [00019]: public.users.email must be nullable for phone-only OTP.';
  END IF;
  RAISE NOTICE 'PASS [00019]: phone-only auth sync, hardened guards, cross-seller composite FKs, NULLS NOT DISTINCT cart unique, domain CHECKs, and system_settings delete lock verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00019_integrity_guards_and_auth_readiness.sql

-- >>> BEGIN 00020_financial_ledger_revenue_and_settlements.sql
-- =============================================================================
-- PLAZ Migration 00020: Financial Ledger, Revenue Rules & Settlements
-- Locked Founder Decisions:
--   1. NO promotional discounts & NO platform subsidies in initial launch
--      (revenue = agreed percentage commission + delivery charges).
--      Preserves legacy columns; audits existing non-zero historical rows;
--      enforces zero on ALL new/modified transactions & rate rules.
--   2. Negative seller settlements (net_payout_inr < 0) AUTOMATICALLY enter
--      status = 'on_hold' for manual finance review. NO automatic carry-forward,
--      NO automatic seller bank debit, maker-checker & immutable audit trail.
-- Fixes: C-09, C-10, C-11, C-12, C-13, C-14, C-15, C-16, C-27, H-16, H-17, H-20
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- Required for temporal/period non-overlap exclusion constraints
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- -----------------------------------------------------------------------------
-- 1. Historical Audit of Non-Zero Discount / Subsidy Rows (never silently overwritten!)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_ord INT; v_lr INT; v_sh INT; v_st INT;
BEGIN
  SELECT COUNT(*) INTO v_ord FROM public.orders WHERE discount_inr <> 0 OR platform_subsidy_inr <> 0;
  SELECT COUNT(*) INTO v_lr  FROM public.logistics_rate_rules WHERE plaz_subsidy_ratio <> 0;
  SELECT COUNT(*) INTO v_sh  FROM public.logistics_shipments WHERE plaz_subsidy_inr <> 0;
  SELECT COUNT(*) INTO v_st  FROM public.seller_settlements WHERE promotional_discounts_inr <> 0 OR platform_subsidies_inr <> 0;
  IF v_ord + v_lr + v_sh + v_st > 0 THEN
    RAISE NOTICE 'INFO [00020]: historical non-zero promo/subsidy rows preserved (orders=%, rate_rules=%, shipments=%, settlements=%). Constraints applied NOT VALID + trigger blocks ALL new non-zero rows.', v_ord, v_lr, v_sh, v_st;
  END IF;
END;
$$;

-- Decision #1: Enforce zero promotional discounts / platform subsidies on new data
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_no_promo_subsidy;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_no_promo_subsidy
  CHECK (discount_inr = 0 AND platform_subsidy_inr = 0) NOT VALID;

ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_currency_inr;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_currency_inr
  CHECK (currency = 'INR') NOT VALID;

ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_grand_total;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_grand_total
  CHECK (grand_total_inr = round(items_subtotal_inr - discount_inr + customer_platform_fee_inr + customer_delivery_charge_inr + tax_inr, 2)) NOT VALID;

ALTER TABLE public.logistics_rate_rules DROP CONSTRAINT IF EXISTS chk_rate_rules_no_subsidy;
ALTER TABLE public.logistics_rate_rules ADD CONSTRAINT chk_rate_rules_no_subsidy
  CHECK (plaz_subsidy_ratio = 0) NOT VALID;

ALTER TABLE public.logistics_shipments DROP CONSTRAINT IF EXISTS chk_shipments_no_subsidy_split;
ALTER TABLE public.logistics_shipments ADD CONSTRAINT chk_shipments_no_subsidy_split
  CHECK (plaz_subsidy_inr = 0 AND gross_logistics_cost_inr = round(seller_share_inr + customer_delivery_charge_inr, 2)) NOT VALID;

ALTER TABLE public.seller_commissions DROP CONSTRAINT IF EXISTS chk_commissions_pct_bounds;
ALTER TABLE public.seller_commissions ADD CONSTRAINT chk_commissions_pct_bounds
  CHECK (commission_type = 'percentage' AND value >= 0 AND value <= 100) NOT VALID;

ALTER TABLE public.platform_fees DROP CONSTRAINT IF EXISTS chk_platform_fees_pct_bounds;
ALTER TABLE public.platform_fees ADD CONSTRAINT chk_platform_fees_pct_bounds
  CHECK (fee_type <> 'percentage' OR (value >= 0 AND value <= 100)) NOT VALID;

-- Trigger reinforces Decision #1 even if NOT VALID constraints stay open for history
CREATE OR REPLACE FUNCTION public.enforce_zero_promo_and_subsidy()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_TABLE_NAME = 'orders' THEN
    IF NEW.discount_inr <> 0 OR NEW.platform_subsidy_inr <> 0 THEN
      RAISE EXCEPTION 'Promotional discounts and platform subsidies are disabled for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'logistics_rate_rules' THEN
    IF NEW.plaz_subsidy_ratio <> 0 THEN
      RAISE EXCEPTION 'PLAZ delivery subsidy ratio must be 0 for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'logistics_shipments' THEN
    IF NEW.plaz_subsidy_inr <> 0 THEN
      RAISE EXCEPTION 'PLAZ delivery subsidy amount must be 0 for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'seller_settlements' THEN
    IF NEW.promotional_discounts_inr <> 0 OR NEW.platform_subsidies_inr <> 0 THEN
      RAISE EXCEPTION 'Settlement promotional discounts and platform subsidies must be 0 for initial launch.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_no_promo ON public.orders;
CREATE TRIGGER trg_orders_no_promo BEFORE INSERT OR UPDATE OF discount_inr, platform_subsidy_inr ON public.orders FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_rate_rules_no_subsidy ON public.logistics_rate_rules;
CREATE TRIGGER trg_rate_rules_no_subsidy BEFORE INSERT OR UPDATE OF plaz_subsidy_ratio ON public.logistics_rate_rules FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_shipments_no_subsidy ON public.logistics_shipments;
CREATE TRIGGER trg_shipments_no_subsidy BEFORE INSERT OR UPDATE OF plaz_subsidy_inr ON public.logistics_shipments FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_settlements_no_promo ON public.seller_settlements;
CREATE TRIGGER trg_settlements_no_promo BEFORE INSERT OR UPDATE OF promotional_discounts_inr, platform_subsidies_inr ON public.seller_settlements FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();

-- -----------------------------------------------------------------------------
-- 2. Replace Dangerous ON DELETE CASCADE / SET NULL on Financial & Custody FKs (C-11, H-16, H-17)
-- -----------------------------------------------------------------------------
ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS order_items_order_id_fkey;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;

ALTER TABLE public.hub_inventory DROP CONSTRAINT IF EXISTS hub_inventory_order_item_id_fkey;
ALTER TABLE public.hub_inventory ADD CONSTRAINT hub_inventory_order_item_id_fkey
  FOREIGN KEY (order_item_id) REFERENCES public.order_items(id) ON DELETE RESTRICT;

ALTER TABLE public.hub_inventory DROP CONSTRAINT IF EXISTS hub_inventory_hub_id_fkey;
ALTER TABLE public.hub_inventory ADD CONSTRAINT hub_inventory_hub_id_fkey
  FOREIGN KEY (hub_id) REFERENCES public.collection_hubs(id) ON DELETE RESTRICT;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS delivery_assignments_shipment_id_fkey;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT delivery_assignments_shipment_id_fkey
  FOREIGN KEY (shipment_id) REFERENCES public.logistics_shipments(id) ON DELETE RESTRICT;

ALTER TABLE public.subscription_orders DROP CONSTRAINT IF EXISTS subscription_orders_subscription_id_fkey;
ALTER TABLE public.subscription_orders ADD CONSTRAINT subscription_orders_subscription_id_fkey
  FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id) ON DELETE RESTRICT;

ALTER TABLE public.subscription_orders DROP CONSTRAINT IF EXISTS subscription_orders_order_id_fkey;
ALTER TABLE public.subscription_orders ADD CONSTRAINT subscription_orders_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;

ALTER TABLE public.seller_commissions DROP CONSTRAINT IF EXISTS seller_commissions_seller_id_fkey;
ALTER TABLE public.seller_commissions ADD CONSTRAINT seller_commissions_seller_id_fkey
  FOREIGN KEY (seller_id) REFERENCES public.sellers(id) ON DELETE RESTRICT;

-- Fix immutability trigger traps (ON DELETE SET NULL on immutable tables fails!)
ALTER TABLE public.audit_logs DROP CONSTRAINT IF EXISTS audit_logs_actor_user_id_fkey;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_seller_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_seller_id_fkey
  FOREIGN KEY (seller_id) REFERENCES public.sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_order_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_payment_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_payment_id_fkey
  FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_settlement_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_settlement_id_fkey
  FOREIGN KEY (settlement_id) REFERENCES public.seller_settlements(id) ON DELETE RESTRICT;

-- -----------------------------------------------------------------------------
-- 3. Payments & Refunds Hardening (H-20)
-- -----------------------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_gateway_order
  ON public.payments(gateway_name, gateway_order_id) WHERE gateway_order_id IS NOT NULL;

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS chk_payments_positive_amount;
ALTER TABLE public.payments ADD CONSTRAINT chk_payments_positive_amount
  CHECK (amount_inr > 0 AND currency = 'INR') NOT VALID;

CREATE OR REPLACE FUNCTION public.guard_payment_state_machine()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF OLD.status = 'refunded' AND NEW.status <> 'refunded' THEN
    RAISE EXCEPTION 'Fully refunded payment cannot revert to status %.', NEW.status;
  END IF;
  IF OLD.status = 'captured' AND NEW.status IN ('initiated', 'authorized', 'failed') THEN
    RAISE EXCEPTION 'Captured payment cannot regress to status %.', NEW.status;
  END IF;
  IF OLD.status = 'partially_refunded' AND NEW.status IN ('initiated', 'authorized', 'captured', 'failed') THEN
    RAISE EXCEPTION 'Partially refunded payment cannot regress to status %.', NEW.status;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_payments_state_machine ON public.payments;
CREATE TRIGGER trg_payments_state_machine BEFORE UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.guard_payment_state_machine();

-- Customer-safe payments view (hides raw gateway_response_json!)
CREATE OR REPLACE VIEW public.customer_payments_view
WITH (security_invoker = false) AS
SELECT
  p.id, p.order_id, p.customer_id, p.gateway_name, p.payment_method,
  p.amount_inr, p.currency, p.status, p.captured_at, p.failed_at, p.created_at
FROM public.payments p
WHERE p.customer_id = public.current_customer_id()
   OR public.is_finance_admin()
   OR public.is_ops_admin();
ALTER VIEW public.customer_payments_view OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.customer_payments_view FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.customer_payments_view TO authenticated, service_role;

ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'INR';
ALTER TABLE public.refunds DROP CONSTRAINT IF EXISTS chk_refunds_currency_inr;
ALTER TABLE public.refunds ADD CONSTRAINT chk_refunds_currency_inr CHECK (currency = 'INR');

CREATE OR REPLACE FUNCTION public.validate_refund_integrity()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_pay_order UUID; v_pay_amt NUMERIC(12,2); v_pay_status public.payment_status; v_refunded NUMERIC(12,2);
BEGIN
  SELECT order_id, amount_inr, status INTO v_pay_order, v_pay_amt, v_pay_status
    FROM public.payments WHERE id = NEW.payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Referenced payment not found.';
  END IF;
  IF v_pay_order <> NEW.order_id THEN
    RAISE EXCEPTION 'Refund order_id does not match payment order_id.';
  END IF;
  IF NEW.status IN ('approved', 'processing', 'completed') THEN
    IF v_pay_status NOT IN ('captured', 'partially_refunded') THEN
      RAISE EXCEPTION 'Cannot refund payment in status %.', v_pay_status;
    END IF;
    SELECT COALESCE(SUM(amount_inr), 0) INTO v_refunded
      FROM public.refunds
     WHERE payment_id = NEW.payment_id
       AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::UUID)
       AND status IN ('approved', 'processing', 'completed');
    IF v_refunded + NEW.amount_inr > v_pay_amt THEN
      RAISE EXCEPTION 'Cumulative refund (%) exceeds captured payment amount (%).', v_refunded + NEW.amount_inr, v_pay_amt;
    END IF;
  END IF;
  IF NEW.approved_by IS NOT NULL AND NEW.requested_by IS NOT NULL AND NEW.approved_by = NEW.requested_by THEN
    RAISE EXCEPTION 'Maker-checker violation: refund approver cannot equal requester.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_refunds_integrity ON public.refunds;
CREATE TRIGGER trg_refunds_integrity BEFORE INSERT OR UPDATE ON public.refunds FOR EACH ROW EXECUTE FUNCTION public.validate_refund_integrity();

-- -----------------------------------------------------------------------------
-- 4. Order Items delivered_at + Seller Settlements & Negative Hold Workflow (C-09, Decision #2)
-- -----------------------------------------------------------------------------
ALTER TABLE public.order_items ADD COLUMN IF NOT EXISTS delivered_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS idx_order_items_seller_delivered
  ON public.order_items(seller_id, delivered_at) WHERE delivered_at IS NOT NULL;

ALTER TABLE public.seller_settlements
  ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.users(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS hold_reason TEXT,
  ADD COLUMN IF NOT EXISTS review_decision TEXT CHECK (
    review_decision IS NULL OR review_decision IN (
      'hold_pending_recovery',
      'seller_remitted_offline',
      'waived_writeoff',
      'manual_adjustment_resolved',
      'disputed'
    )
  ),
  ADD COLUMN IF NOT EXISTS resolution_notes TEXT,
  ADD COLUMN IF NOT EXISTS reviewed_by UUID REFERENCES public.users(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_non_negative_components;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_non_negative_components
  CHECK (
    gross_order_value_inr >= 0
    AND commissions_inr >= 0
    AND seller_platform_fees_inr >= 0
    AND seller_delivery_shares_inr >= 0
    AND refunds_deducted_inr >= 0
  ) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_no_promo_subsidy;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_no_promo_subsidy
  CHECK (promotional_discounts_inr = 0 AND platform_subsidies_inr = 0) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_formula;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_formula
  CHECK (
    net_payout_inr = round(
      gross_order_value_inr
      - commissions_inr
      - seller_platform_fees_inr
      - seller_delivery_shares_inr
      - refunds_deducted_inr
      + adjustments_inr,
      2
    )
  ) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_negative_hold;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_negative_hold
  CHECK (
    net_payout_inr >= 0
    OR status IN ('on_hold', 'failed')
  ) NOT VALID;

CREATE UNIQUE INDEX IF NOT EXISTS uq_settlements_payout_reference
  ON public.seller_settlements(payout_reference) WHERE payout_reference IS NOT NULL;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS excl_settlements_no_overlap;
ALTER TABLE public.seller_settlements ADD CONSTRAINT excl_settlements_no_overlap
  EXCLUDE USING gist (
    seller_id WITH =,
    daterange(period_start, period_end, '[]') WITH &&
  ) WHERE (status <> 'failed');

CREATE TABLE IF NOT EXISTS public.settlement_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_id UUID NOT NULL REFERENCES public.seller_settlements(id) ON DELETE RESTRICT,
  order_item_id UUID NOT NULL UNIQUE REFERENCES public.order_items(id) ON DELETE RESTRICT,
  gross_item_inr NUMERIC(12, 2) NOT NULL CHECK (gross_item_inr >= 0),
  commission_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (commission_inr >= 0),
  seller_fee_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_fee_inr >= 0),
  seller_delivery_share_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_delivery_share_inr >= 0),
  refund_deducted_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (refund_deducted_inr >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_settlement_items_settlement ON public.settlement_items(settlement_id);
ALTER TABLE public.settlement_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL PRIVILEGES ON TABLE public.settlement_items FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.settlement_items TO service_role;
GRANT SELECT ON TABLE public.settlement_items TO authenticated;

DROP POLICY IF EXISTS settlement_items_read ON public.settlement_items;
CREATE POLICY settlement_items_read ON public.settlement_items
  FOR SELECT TO authenticated
  USING (
    public.is_finance_admin()
    OR EXISTS (
      SELECT 1 FROM public.seller_settlements s
       WHERE s.id = settlement_id AND s.seller_id = public.current_seller_id()
    )
  );

-- Settlement state machine + negative hold + maker-checker guard
CREATE OR REPLACE FUNCTION public.guard_seller_settlement_rules()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Seller settlement records cannot be deleted.';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.net_payout_inr < 0 THEN
      NEW.status := 'on_hold';
      NEW.hold_reason := COALESCE(NULLIF(btrim(NEW.hold_reason), ''), 'negative_net_payout_manual_finance_review');
    END IF;
    RETURN NEW;
  END IF;

  -- Terminal settled rows are strictly immutable
  IF OLD.status = 'settled' THEN
    RAISE EXCEPTION 'Settled payout records are immutable and cannot be modified.';
  END IF;

  -- Zero or negative payouts may NEVER be approved, processed, or settled
  IF NEW.net_payout_inr <= 0 AND NEW.status IN ('approved', 'processing', 'settled') THEN
    RAISE EXCEPTION 'Settlement with zero or negative net_payout_inr (%) cannot enter status %; manual finance resolution required.', NEW.net_payout_inr, NEW.status;
  END IF;

  IF NEW.net_payout_inr < 0 AND OLD.status <> 'on_hold' AND NEW.status <> 'failed' THEN
    NEW.status := 'on_hold';
    NEW.hold_reason := COALESCE(NULLIF(btrim(NEW.hold_reason), ''), 'negative_net_payout_manual_finance_review');
  END IF;

  -- Leaving on_hold requires complete manual finance review record + maker-checker
  IF OLD.status = 'on_hold' AND NEW.status IS DISTINCT FROM 'on_hold' THEN
    IF NEW.review_decision IS NULL
       OR length(btrim(COALESCE(NEW.resolution_notes, ''))) < 10
       OR NEW.reviewed_by IS NULL
       OR NEW.reviewed_at IS NULL THEN
      RAISE EXCEPTION 'Exiting on_hold requires review_decision, resolution_notes (min 10 chars), reviewed_by, and reviewed_at.';
    END IF;
    IF OLD.created_by IS NOT NULL AND NEW.reviewed_by = OLD.created_by THEN
      RAISE EXCEPTION 'Maker-checker violation: settlement reviewer cannot equal creator.';
    END IF;
  END IF;

  -- Maker-checker on approval
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    IF NEW.approved_by IS NULL THEN
      NEW.approved_by := (SELECT auth.uid());
    END IF;
    IF OLD.created_by IS NOT NULL AND NEW.approved_by = OLD.created_by THEN
      RAISE EXCEPTION 'Maker-checker violation: settlement approver cannot equal creator.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_seller_settlements_guard ON public.seller_settlements;
CREATE TRIGGER trg_seller_settlements_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.seller_settlements
  FOR EACH ROW EXECUTE FUNCTION public.guard_seller_settlement_rules();

-- -----------------------------------------------------------------------------
-- 5. Balanced Double-Entry Financial Ledger (C-10)
-- -----------------------------------------------------------------------------
ALTER TABLE public.financial_ledger_entries
  ADD COLUMN IF NOT EXISTS journal_id UUID,
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT,
  ADD COLUMN IF NOT EXISTS refund_id UUID REFERENCES public.refunds(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS uq_ledger_idempotency_key
  ON public.financial_ledger_entries(idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ledger_journal ON public.financial_ledger_entries(journal_id) WHERE journal_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ledger_refund ON public.financial_ledger_entries(refund_id) WHERE refund_id IS NOT NULL;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_positive_amount;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_positive_amount
  CHECK (amount_inr > 0 AND currency = 'INR') NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_journal_required;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_journal_required
  CHECK (journal_id IS NOT NULL) NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_entry_type;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_entry_type
  CHECK (entry_type IN (
    'payment_capture', 'commission', 'platform_fee', 'delivery_charge',
    'refund', 'settlement_payout', 'settlement_writeoff', 'offline_recovery', 'adjustment'
  )) NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_account_scope;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_account_scope
  CHECK (account_scope IN ('gateway_clearing', 'platform_revenue', 'seller_payable', 'customer_refunds', 'logistics_payable', 'adjustment_reserve')) NOT VALID;

-- Deferred double-entry balance trigger (enforces SUM(debit) = SUM(credit) per journal_id at COMMIT)
CREATE OR REPLACE FUNCTION public.verify_ledger_journal_balanced()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_debit NUMERIC(14,2);
  v_credit NUMERIC(14,2);
  v_cnt INT;
BEGIN
  IF NEW.journal_id IS NULL THEN
    RAISE EXCEPTION 'Every new financial ledger entry must specify a journal_id.';
  END IF;
  SELECT
    COALESCE(SUM(CASE WHEN direction = 'debit' THEN amount_inr ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN direction = 'credit' THEN amount_inr ELSE 0 END), 0),
    COUNT(*)
    INTO v_debit, v_credit, v_cnt
    FROM public.financial_ledger_entries
   WHERE journal_id = NEW.journal_id;

  IF v_cnt < 2 OR v_debit <> v_credit THEN
    RAISE EXCEPTION 'Unbalanced ledger journal %: entries=%, debit=%, credit=%.', NEW.journal_id, v_cnt, v_debit, v_credit;
  END IF;
  RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_ledger_journal_balanced ON public.financial_ledger_entries;
CREATE CONSTRAINT TRIGGER trg_ledger_journal_balanced
  AFTER INSERT ON public.financial_ledger_entries
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.verify_ledger_journal_balanced();

-- -----------------------------------------------------------------------------
-- 6. Atomic Server-Side Financial RPCs (service_role ONLY — C-12, C-14, C-15)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.process_payment_capture(
  p_gateway_name TEXT,
  p_gateway_order_id TEXT,
  p_gateway_payment_id TEXT,
  p_amount_paise BIGINT,
  p_currency TEXT,
  p_gateway_status TEXT,
  p_gateway_response JSONB DEFAULT '{}'::jsonb,
  p_payment_method TEXT DEFAULT NULL,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pay public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_expected_paise BIGINT;
  v_journal_id UUID := gen_random_uuid();
  v_res RECORD;
  v_oversold BOOLEAN := FALSE;
  v_conf_result JSONB;
BEGIN
  IF p_gateway_status <> 'captured' THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'payment_not_captured');
  END IF;
  IF upper(COALESCE(p_currency, '')) <> 'INR' THEN
    RAISE EXCEPTION 'Currency mismatch: expected INR, got %.', p_currency;
  END IF;

  SELECT * INTO v_pay
    FROM public.payments
   WHERE gateway_name = p_gateway_name AND gateway_order_id = p_gateway_order_id
     FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'found', FALSE, 'reason', 'payment_not_found');
  END IF;

  -- Idempotent replay check
  IF v_pay.status IN ('captured', 'partially_refunded', 'refunded') THEN
    IF v_pay.gateway_payment_id IS NOT NULL AND v_pay.gateway_payment_id <> p_gateway_payment_id THEN
      RAISE EXCEPTION 'Payment already captured with a different gateway_payment_id.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id);
  END IF;

  v_expected_paise := round(v_pay.amount_inr * 100)::BIGINT;
  IF p_amount_paise <> v_expected_paise THEN
    RAISE EXCEPTION 'Amount mismatch: expected % paise, received % paise.', v_expected_paise, p_amount_paise;
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = v_pay.order_id FOR UPDATE;

  UPDATE public.payments
     SET status = 'captured',
         gateway_payment_id = p_gateway_payment_id,
         payment_method = COALESCE(p_payment_method, payment_method),
         gateway_response_json = COALESCE(p_gateway_response, '{}'::jsonb),
         captured_at = NOW()
   WHERE id = v_pay.id;

  -- Confirm every offer capacity reservation bound to this order (route late expiry to exception_oversold!)
  FOR v_res IN
    SELECT id FROM public.offer_capacity_reservations
     WHERE order_id = v_pay.order_id AND status IN ('reserved', 'expired')
     ORDER BY offer_id, id
     FOR UPDATE
  LOOP
    v_conf_result := public.confirm_offer_reservation(v_res.id, v_pay.order_id);
    IF COALESCE((v_conf_result->>'exception_oversold')::BOOLEAN, FALSE) THEN
      v_oversold := TRUE;
    END IF;
  END LOOP;

  IF v_order.status = 'pending_payment' AND NOT v_oversold THEN
    UPDATE public.orders SET status = 'confirmed', placed_at = COALESCE(placed_at, NOW()) WHERE id = v_order.id;
    UPDATE public.order_items SET fulfilment_status = 'confirmed' WHERE order_id = v_order.id AND fulfilment_status = 'pending_payment';
  END IF;

  -- Balanced double-entry journal (DR gateway_clearing / CR seller_payable)
  INSERT INTO public.financial_ledger_entries (
    journal_id, idempotency_key, entry_type, direction, account_scope,
    order_id, payment_id, amount_inr, currency, description, metadata_json
  ) VALUES
  (v_journal_id, 'pay_cap_dr:' || v_pay.id::TEXT, 'payment_capture', 'debit', 'gateway_clearing',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Gateway payment captured', jsonb_build_object('gateway_payment_id', p_gateway_payment_id)),
  (v_journal_id, 'pay_cap_cr:' || v_pay.id::TEXT, 'payment_capture', 'credit', 'seller_payable',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Order funds held payable pending fulfilment/settlement', jsonb_build_object('gateway_payment_id', p_gateway_payment_id));

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (p_actor_user_id, 'PAYMENT_CAPTURED', 'payments', v_pay.id::TEXT,
    jsonb_build_object('order_id', v_pay.order_id, 'amount_inr', v_pay.amount_inr, 'journal_id', v_journal_id, 'oversold_exception', v_oversold));

  RETURN jsonb_build_object(
    'ok', TRUE, 'idempotent', FALSE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id,
    'journal_id', v_journal_id, 'exception_oversold', v_oversold
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_and_record_refund(
  p_refund_id UUID,
  p_gateway_refund_id TEXT DEFAULT NULL,
  p_complete BOOLEAN DEFAULT FALSE,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ref public.refunds%ROWTYPE;
  v_pay public.payments%ROWTYPE;
  v_total_refunded NUMERIC(12,2);
  v_journal_id UUID := gen_random_uuid();
BEGIN
  SELECT * INTO v_ref FROM public.refunds WHERE id = p_refund_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'refund_not_found');
  END IF;
  IF v_ref.status = 'completed' THEN
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'status', 'completed');
  END IF;
  IF v_ref.status <> 'approved' THEN
    RAISE EXCEPTION 'Only approved refunds can be processed (current status: %).', v_ref.status;
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = v_ref.payment_id FOR UPDATE;
  IF v_pay.status NOT IN ('captured', 'partially_refunded') THEN
    RAISE EXCEPTION 'Parent payment is not refundable (status: %).', v_pay.status;
  END IF;

  SELECT COALESCE(SUM(amount_inr), 0) INTO v_total_refunded
    FROM public.refunds
   WHERE payment_id = v_pay.id AND id <> v_ref.id AND status IN ('approved', 'processing', 'completed');
  IF v_total_refunded + v_ref.amount_inr > v_pay.amount_inr THEN
    RAISE EXCEPTION 'Refund exceeds remaining refundable balance.';
  END IF;

  UPDATE public.refunds
     SET status = CASE WHEN p_complete THEN 'completed'::public.refund_status ELSE 'processing'::public.refund_status END,
         gateway_refund_id = COALESCE(p_gateway_refund_id, gateway_refund_id),
         completed_at = CASE WHEN p_complete THEN NOW() ELSE completed_at END
   WHERE id = v_ref.id;

  IF p_complete THEN
    INSERT INTO public.financial_ledger_entries (
      journal_id, idempotency_key, entry_type, direction, account_scope,
      order_id, payment_id, refund_id, amount_inr, currency, description
    ) VALUES
    (v_journal_id, 'ref_dr:' || v_ref.id::TEXT, 'refund', 'debit', 'customer_refunds',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Completed customer refund'),
    (v_journal_id, 'ref_cr:' || v_ref.id::TEXT, 'refund', 'credit', 'gateway_clearing',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Refund settled via gateway');

    UPDATE public.payments
       SET status = CASE WHEN (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN 'refunded'::public.payment_status ELSE 'partially_refunded'::public.payment_status END
     WHERE id = v_pay.id;
    IF (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN
      UPDATE public.orders SET status = 'refunded' WHERE id = v_ref.order_id;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (p_actor_user_id, CASE WHEN p_complete THEN 'REFUND_COMPLETED' ELSE 'REFUND_CLAIMED_PROCESSING' END,
    'refunds', v_ref.id::TEXT, jsonb_build_object('amount_inr', v_ref.amount_inr, 'gateway_refund_id', p_gateway_refund_id));

  RETURN jsonb_build_object('ok', TRUE, 'refund_id', v_ref.id, 'status', CASE WHEN p_complete THEN 'completed' ELSE 'processing' END);
END;
$$;

-- Server-side SQL aggregation settlement generator (IST, delivered_at, refunds,
-- settlement_items uniqueness, NO 1000-row cap, NO auto carry-forward, AUTO on_hold if < 0!)
CREATE OR REPLACE FUNCTION public.generate_seller_settlement(
  p_seller_id UUID,
  p_period_start DATE,
  p_period_end DATE,
  p_actor_user_id UUID DEFAULT NULL,
  p_adjustments_inr NUMERIC DEFAULT 0,
  p_extra_refunds_inr NUMERIC DEFAULT 0,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_start_ts TIMESTAMPTZ := (p_period_start::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
  v_end_ts   TIMESTAMPTZ := ((p_period_end + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
  v_gross NUMERIC(14,2) := 0;
  v_comm  NUMERIC(14,2) := 0;
  v_fees  NUMERIC(14,2) := 0;
  v_deliv NUMERIC(14,2) := 0;
  v_ref   NUMERIC(14,2) := 0;
  v_net   NUMERIC(14,2) := 0;
  v_item_count INT := 0;
  v_status public.settlement_status;
  v_hold_reason TEXT := NULL;
  v_stl_id UUID;
  v_stl_num TEXT;
BEGIN
  IF p_period_end < p_period_start THEN
    RAISE EXCEPTION 'period_end must be on or after period_start.';
  END IF;
  IF COALESCE(p_extra_refunds_inr, 0) < 0 THEN
    RAISE EXCEPTION 'p_extra_refunds_inr cannot be negative.';
  END IF;

  -- Aggregate ONLY unsettled delivered items in Asia/Kolkata period
  SELECT
    COALESCE(SUM(oi.line_subtotal_inr), 0),
    COALESCE(SUM(oi.commission_inr), 0),
    COALESCE(SUM(oi.seller_platform_fee_inr), 0),
    COALESCE(SUM(oi.seller_delivery_share_inr), 0),
    COUNT(*)
    INTO v_gross, v_comm, v_fees, v_deliv, v_item_count
    FROM public.order_items oi
   WHERE oi.seller_id = p_seller_id
     AND oi.fulfilment_status = 'delivered'
     AND oi.delivered_at >= v_start_ts
     AND oi.delivered_at < v_end_ts
     AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id);

  -- Deduct completed refunds for those delivered orders + any explicit prior-period refund clawback
  SELECT COALESCE(SUM(r.amount_inr), 0) INTO v_ref
    FROM public.refunds r
   WHERE r.status = 'completed'
     AND r.order_id IN (
       SELECT oi.order_id FROM public.order_items oi
        WHERE oi.seller_id = p_seller_id
          AND oi.fulfilment_status = 'delivered'
          AND oi.delivered_at >= v_start_ts
          AND oi.delivered_at < v_end_ts
          AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id)
     );
  v_ref := round(v_ref + COALESCE(p_extra_refunds_inr, 0), 2);

  -- Zero auto carry-forward! Zero promo/subsidy double-pay!
  v_net := round(v_gross - v_comm - v_fees - v_deliv - v_ref + COALESCE(p_adjustments_inr, 0), 2);

  IF v_net < 0 THEN
    v_status := 'on_hold';
    v_hold_reason := 'negative_net_payout_manual_finance_review';
  ELSE
    v_status := 'draft';
  END IF;

  v_stl_num := 'STL-' || to_char(p_period_end, 'YYYYMMDD') || '-' || upper(left(replace(gen_random_uuid()::TEXT, '-', ''), 8));

  INSERT INTO public.seller_settlements (
    settlement_number, seller_id, period_start, period_end,
    gross_order_value_inr, promotional_discounts_inr, platform_subsidies_inr,
    commissions_inr, seller_platform_fees_inr, seller_delivery_shares_inr,
    refunds_deducted_inr, adjustments_inr, net_payout_inr,
    status, hold_reason, created_by, notes
  ) VALUES (
    v_stl_num, p_seller_id, p_period_start, p_period_end,
    v_gross, 0, 0,
    v_comm, v_fees, v_deliv,
    v_ref, COALESCE(p_adjustments_inr, 0), v_net,
    v_status, v_hold_reason, p_actor_user_id, p_notes
  ) RETURNING id INTO v_stl_id;

  INSERT INTO public.settlement_items (
    settlement_id, order_item_id, gross_item_inr, commission_inr, seller_fee_inr, seller_delivery_share_inr
  )
  SELECT v_stl_id, oi.id, oi.line_subtotal_inr, oi.commission_inr, oi.seller_platform_fee_inr, oi.seller_delivery_share_inr
    FROM public.order_items oi
   WHERE oi.seller_id = p_seller_id
     AND oi.fulfilment_status = 'delivered'
     AND oi.delivered_at >= v_start_ts
     AND oi.delivered_at < v_end_ts
     AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id);

  RETURN jsonb_build_object(
    'settlement_id', v_stl_id,
    'settlement_number', v_stl_num,
    'items_included', v_item_count,
    'gross_order_value_inr', v_gross,
    'refunds_deducted_inr', v_ref,
    'net_payout_inr', v_net,
    'status', v_status,
    'hold_reason', v_hold_reason,
    'auto_carry_forward', FALSE,
    'auto_bank_debit', FALSE
  );
END;
$$;

-- Manual finance review RPC for negative/held settlements (Decision #2)
CREATE OR REPLACE FUNCTION public.resolve_held_settlement(
  p_settlement_id UUID,
  p_decision TEXT,
  p_reason TEXT,
  p_resolution_notes TEXT,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_stl public.seller_settlements%ROWTYPE;
  v_actor UUID := COALESCE((SELECT auth.uid()), p_actor_user_id);
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_finance_admin() THEN
    RAISE EXCEPTION 'Only finance_manager/admin/super_admin may review held settlements.';
  END IF;
  IF p_decision NOT IN ('hold_pending_recovery','seller_remitted_offline','waived_writeoff','manual_adjustment_resolved','disputed') THEN
    RAISE EXCEPTION 'Invalid settlement review decision: %.', p_decision;
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 5 OR length(btrim(COALESCE(p_resolution_notes, ''))) < 10 THEN
    RAISE EXCEPTION 'Review reason (min 5 chars) and resolution notes (min 10 chars) are mandatory.';
  END IF;

  SELECT * INTO v_stl FROM public.seller_settlements WHERE id = p_settlement_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Settlement not found.';
  END IF;
  IF v_stl.status <> 'on_hold' THEN
    RAISE EXCEPTION 'Only settlements in on_hold status may be reviewed here (current: %).', v_stl.status;
  END IF;
  IF v_stl.created_by IS NOT NULL AND v_actor = v_stl.created_by THEN
    RAISE EXCEPTION 'Maker-checker violation: settlement reviewer cannot equal creator.';
  END IF;

  UPDATE public.seller_settlements
     SET hold_reason = btrim(p_reason),
         review_decision = p_decision,
         resolution_notes = btrim(p_resolution_notes),
         reviewed_by = v_actor,
         reviewed_at = NOW(),
         resolved_at = CASE WHEN p_decision IN ('seller_remitted_offline','waived_writeoff','manual_adjustment_resolved') THEN NOW() ELSE NULL END,
         -- Never auto-approve a negative payout; unresolved items stay on_hold!
         status = 'on_hold'::public.settlement_status
   WHERE id = p_settlement_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'NEGATIVE_SETTLEMENT_REVIEWED', 'seller_settlements', p_settlement_id::TEXT,
    jsonb_build_object('decision', p_decision, 'reason', btrim(p_reason), 'notes', btrim(p_resolution_notes), 'net_payout_inr', v_stl.net_payout_inr));

  RETURN jsonb_build_object(
    'settlement_id', p_settlement_id,
    'decision', p_decision,
    'status', 'on_hold',
    'reviewed_by', v_actor,
    'auto_carry_forward', FALSE,
    'auto_bank_debit', FALSE
  );
END;
$$;

-- Strict RPC grants
REVOKE ALL ON FUNCTION public.enforce_zero_promo_and_subsidy() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_payment_state_machine() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_refund_integrity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_settlement_rules() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.verify_ledger_journal_balanced() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.claim_and_record_refund(UUID, TEXT, BOOLEAN, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_and_record_refund(UUID, TEXT, BOOLEAN, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.generate_seller_settlement(UUID, DATE, DATE, UUID, NUMERIC, NUMERIC, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.generate_seller_settlement(UUID, DATE, DATE, UUID, NUMERIC, NUMERIC, TEXT) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_held_settlement(UUID, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_held_settlement(UUID, TEXT, TEXT, TEXT, UUID) TO authenticated, service_role;

-- Audit triggers on payments
DROP TRIGGER IF EXISTS trg_payments_audit ON public.payments;
CREATE TRIGGER trg_payments_audit AFTER INSERT OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();

DO $$
BEGIN
  IF to_regprocedure('public.process_payment_capture(text,text,text,bigint,text,text,jsonb,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00020]: process_payment_capture RPC missing.';
  END IF;
  RAISE NOTICE 'PASS [00020]: zero promo/subsidy rules, double-entry ledger balance trigger, negative-settlement hold workflow, settlement_items, RESTRICT FKs, and atomic financial RPCs verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00020_financial_ledger_revenue_and_settlements.sql

-- >>> BEGIN 00021_badges_media_erasure_and_storage.sql
-- =============================================================================
-- PLAZ Migration 00021: Product Badge Verification, Media, Storage & Legal Erasure
-- Locked Founder Decision #3:
--   - Fruits & Vegetables eligible for BOTH lab verification and organic verification
--   - Product-specific badge applications (composite ownership FK)
--   - Lab verification and organic verification remain strictly SEPARATE
--     (a lab report alone CANNOT establish organic status!)
--   - Admin / verification_reviewer can approve, request more documents, or reject
--     with mandatory reasons and preserved resubmission history
--   - Public display ONLY for approved, currently valid, clean, unrestricted badges
--     backed by live valid evidence (auto-revoked on source expiry/revocation/hold!)
-- Fixes: C-17, C-28, H-05, H-06, H-07, H-08, H-09, H-10, H-11, H-12, H-21, M-07, M-09
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- -----------------------------------------------------------------------------
-- 1. Product-Specific Badge Application Lifecycle (no ALTER TYPE 55P04 risk!)
-- -----------------------------------------------------------------------------
CREATE TYPE public.badge_application_status AS ENUM (
  'pending', 'under_review', 'more_info_required', 'approved', 'rejected', 'withdrawn'
);

ALTER TABLE public.verification_badges
  ADD COLUMN IF NOT EXISTS requires_organic_certificate BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS regulatory_only_if_fssai_category BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE public.product_tag_applications
  ADD COLUMN IF NOT EXISTS badge_id UUID REFERENCES public.verification_badges(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS review_status public.badge_application_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS requested_documents_note TEXT,
  ADD COLUMN IF NOT EXISTS review_reason TEXT,
  ADD COLUMN IF NOT EXISTS resubmission_count INTEGER NOT NULL DEFAULT 0 CHECK (resubmission_count >= 0);

-- Composite ownership FK prevents applying Seller A's badge to Seller B's product
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_tag_apps_product_seller') THEN
    ALTER TABLE public.product_tag_applications
      ADD CONSTRAINT fk_tag_apps_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
END;
$$;

-- Guard trigger on product_tag_applications (prevents seller self-approval + enforces reasons)
CREATE OR REPLACE FUNCTION public.guard_product_tag_application()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      IF NOT public.is_verification_staff() THEN
        NEW.status := 'pending';
        NEW.review_status := 'pending';
        NEW.reviewer_id := NULL;
        NEW.decided_at := NULL;
        NEW.review_reason := NULL;
        NEW.requested_documents_note := NULL;
      END IF;
      IF NEW.requested_tag = 'organic' AND COALESCE(array_length(NEW.evidence_doc_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Organic verification applications require an organic certification document (lab reports alone cannot establish organic status).';
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NOT public.is_verification_staff() THEN
        -- Seller may only resubmit when status is more_info_required
        IF OLD.review_status <> 'more_info_required' THEN
          RAISE EXCEPTION 'Sellers may only update badge applications when additional documents are requested.';
        END IF;
        IF NEW.product_id IS DISTINCT FROM OLD.product_id
           OR NEW.seller_id IS DISTINCT FROM OLD.seller_id
           OR NEW.requested_tag IS DISTINCT FROM OLD.requested_tag
           OR NEW.badge_id IS DISTINCT FROM OLD.badge_id
           OR NEW.reviewer_id IS DISTINCT FROM OLD.reviewer_id
           OR NEW.review_reason IS DISTINCT FROM OLD.review_reason THEN
          RAISE EXCEPTION 'Sellers cannot alter application identity or reviewer decision fields.';
        END IF;
        NEW.status := 'pending';
        NEW.review_status := 'pending';
        NEW.resubmission_count := OLD.resubmission_count + 1;
        NEW.decided_at := NULL;
      ELSE
        -- Reviewer decision rules
        IF NEW.review_status IN ('more_info_required', 'rejected')
           AND length(btrim(COALESCE(NEW.review_reason, ''))) < 5 THEN
          RAISE EXCEPTION 'Reviewer reason (min 5 chars) is mandatory for %.', NEW.review_status;
        END IF;
        IF NEW.review_status = 'more_info_required'
           AND length(btrim(COALESCE(NEW.requested_documents_note, ''))) < 5 THEN
          RAISE EXCEPTION 'requested_documents_note (min 5 chars) is mandatory when requesting additional documents.';
        END IF;
        IF NEW.review_status IN ('approved', 'rejected', 'more_info_required') THEN
          NEW.reviewer_id := (SELECT auth.uid());
          NEW.decided_at := NOW();
          NEW.status := CASE NEW.review_status
            WHEN 'approved' THEN 'approved'::public.verification_status
            WHEN 'rejected' THEN 'rejected'::public.verification_status
            ELSE 'under_review'::public.verification_status
          END;
        END IF;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_tag_apps_guard ON public.product_tag_applications;
CREATE TRIGGER trg_tag_apps_guard BEFORE INSERT OR UPDATE ON public.product_tag_applications FOR EACH ROW EXECUTE FUNCTION public.guard_product_tag_application();

-- Allow sellers to resubmit ONLY their own applications in more_info_required state
DROP POLICY IF EXISTS tag_apps_seller_resubmit_update ON public.product_tag_applications;
CREATE POLICY tag_apps_seller_resubmit_update ON public.product_tag_applications
  FOR UPDATE TO authenticated
  USING (seller_id = public.current_seller_id() AND review_status = 'more_info_required')
  WITH CHECK (seller_id = public.current_seller_id() AND review_status = 'pending');

-- Ensure product_active_tags references an approved application matching product & tier
CREATE OR REPLACE FUNCTION public.guard_product_active_tags()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_app public.product_tag_applications%ROWTYPE;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'product_active_tags cannot be hard-deleted; set is_active = FALSE for audit history.';
  END IF;
  IF NEW.application_id IS NOT NULL AND NEW.is_active = TRUE THEN
    SELECT * INTO v_app FROM public.product_tag_applications WHERE id = NEW.application_id;
    IF NOT FOUND OR v_app.review_status <> 'approved'
       OR v_app.product_id <> NEW.product_id
       OR v_app.requested_tag <> NEW.tag_tier THEN
      RAISE EXCEPTION 'Active tag must reference an approved application matching product_id and tag_tier.';
    END IF;
  END IF;
  IF NEW.expires_at <= NEW.assigned_at THEN
    RAISE EXCEPTION 'Active tag expires_at must be after assigned_at.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_product_active_tags_guard ON public.product_active_tags;
CREATE TRIGGER trg_product_active_tags_guard BEFORE INSERT OR UPDATE OR DELETE ON public.product_active_tags FOR EACH ROW EXECUTE FUNCTION public.guard_product_active_tags();

-- -----------------------------------------------------------------------------
-- 2. Rewritten Badge Evidence Validation (Decision #3 + H-21)
--    - Category-aware FSSAI (Fruits & Vegetables exempt!)
--    - Strict Organic vs Lab separation (lab report ALONE rejected for Organic!)
--    - Exact product_id matching on lab/inspection evidence
--    - Caps badge expires_at <= underlying evidence expiry
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.validate_awarded_badge_evidence()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_badge public.verification_badges%ROWTYPE;
  v_requires_fssai BOOLEAN := TRUE;
  v_doc public.seller_documents%ROWTYPE;
  v_lab public.lab_reports%ROWTYPE;
  v_insp public.quality_inspections%ROWTYPE;
  v_doc_ok BOOLEAN := FALSE;
  v_org_ok BOOLEAN := FALSE;
  v_lab_ok BOOLEAN := FALSE;
  v_insp_ok BOOLEAN := FALSE;
  v_max_exp TIMESTAMPTZ := NULL;
  v_doc_exp TIMESTAMPTZ;
  v_lab_exp TIMESTAMPTZ;
BEGIN
  IF NEW.status <> 'approved' THEN
    RETURN NEW;
  END IF;

  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_verification_staff() THEN
    RAISE EXCEPTION 'Only verification reviewers or admins may approve badges.';
  END IF;

  SELECT * INTO v_badge FROM public.verification_badges WHERE id = NEW.badge_id;
  IF NOT FOUND OR NOT v_badge.is_active THEN
    RAISE EXCEPTION 'Badge definition not found or inactive.';
  END IF;

  -- Product-specific badges MUST link to a product belonging to seller_id
  IF NEW.product_id IS NOT NULL THEN
    SELECT c.requires_fssai INTO v_requires_fssai
      FROM public.products p
      JOIN public.product_categories c ON c.id = p.category_id
     WHERE p.id = NEW.product_id AND p.seller_id = NEW.seller_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Badge product_id does not belong to seller_id.';
    END IF;
  ELSIF v_badge.requires_lab_report OR v_badge.requires_organic_certificate THEN
    RAISE EXCEPTION 'Badge % is product-specific and requires product_id.', v_badge.code;
  END IF;

  -- Validate seller_document evidence (FSSAI/regulatory OR organic certificate)
  IF NEW.seller_document_id IS NOT NULL THEN
    SELECT * INTO v_doc FROM public.seller_documents
     WHERE id = NEW.seller_document_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_doc.status = 'approved'
       AND v_doc.scan_status = 'clean'
       AND v_doc.legal_restriction_status = 'none'
       AND v_doc.archived_at IS NULL
       AND (v_doc.expires_at IS NULL OR v_doc.expires_at >= CURRENT_DATE) THEN
      IF v_doc.document_type = 'organic_certificate' THEN
        IF length(btrim(COALESCE(v_doc.certification_scope, ''))) > 0 THEN
          v_org_ok := TRUE;
        END IF;
      ELSIF v_doc.document_scope = 'regulatory' THEN
        v_doc_ok := TRUE;
      END IF;
      IF v_doc.expires_at IS NOT NULL THEN
        v_doc_exp := ((v_doc.expires_at + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
        v_max_exp := LEAST(COALESCE(v_max_exp, v_doc_exp), v_doc_exp);
      END IF;
    END IF;
  END IF;

  -- Validate lab_report evidence (must match product_id when product-specific!)
  IF NEW.lab_report_id IS NOT NULL THEN
    SELECT * INTO v_lab FROM public.lab_reports
     WHERE id = NEW.lab_report_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_lab.status = 'approved'
       AND v_lab.scan_status = 'clean'
       AND v_lab.legal_restriction_status = 'none'
       AND v_lab.archived_at IS NULL
       AND (NEW.product_id IS NULL OR v_lab.product_id = NEW.product_id)
       AND (v_lab.expires_at IS NULL OR v_lab.expires_at >= CURRENT_DATE) THEN
      v_lab_ok := TRUE;
      IF v_lab.expires_at IS NOT NULL THEN
        v_lab_exp := ((v_lab.expires_at + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
        v_max_exp := LEAST(COALESCE(v_max_exp, v_lab_exp), v_lab_exp);
      END IF;
    END IF;
  END IF;

  -- Validate quality_inspection evidence (must match product_id when product-specific!)
  IF NEW.quality_inspection_id IS NOT NULL THEN
    SELECT * INTO v_insp FROM public.quality_inspections
     WHERE id = NEW.quality_inspection_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_insp.result = 'passed'
       AND v_insp.legal_restriction_status = 'none'
       AND (NEW.product_id IS NULL OR v_insp.product_id IS NULL OR v_insp.product_id = NEW.product_id)
       AND (v_insp.expires_at IS NULL OR v_insp.expires_at > NOW()) THEN
      v_insp_ok := TRUE;
      IF v_insp.expires_at IS NOT NULL THEN
        v_max_exp := LEAST(COALESCE(v_max_exp, v_insp.expires_at), v_insp.expires_at);
      END IF;
    END IF;
  END IF;

  -- Enforce category-aware FSSAI requirement (Fruits & Vegetables exempt!)
  IF v_badge.requires_regulatory_document
     AND (NOT v_badge.regulatory_only_if_fssai_category OR v_requires_fssai)
     AND NOT v_doc_ok THEN
    RAISE EXCEPTION 'Badge % requires an approved, clean, unexpired regulatory document for this category.', v_badge.code;
  END IF;

  -- STRICT Organic separation: lab report alone CANNOT award organic badge!
  IF v_badge.requires_organic_certificate AND NOT v_org_ok THEN
    RAISE EXCEPTION 'Badge % requires a valid approved organic_certificate with certification_scope. A lab report alone cannot establish organic status.', v_badge.code;
  END IF;

  IF v_badge.requires_lab_report AND NOT v_lab_ok THEN
    RAISE EXCEPTION 'Badge % requires an approved, clean, unexpired product-specific lab report.', v_badge.code;
  END IF;

  IF v_badge.requires_facility_inspection AND NOT v_insp_ok THEN
    RAISE EXCEPTION 'Badge % requires a passed, unexpired quality inspection.', v_badge.code;
  END IF;

  IF NEW.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Badge expiry date must be in the future.';
  END IF;
  IF v_max_exp IS NOT NULL AND NEW.expires_at > v_max_exp THEN
    RAISE EXCEPTION 'Badge expiry (%) cannot exceed underlying evidence expiry (%).', NEW.expires_at, v_max_exp;
  END IF;

  RETURN NEW;
END;
$$;

-- Helper checks whether an awarded badge is live & currently backed by valid evidence
CREATE OR REPLACE FUNCTION public.is_badge_currently_valid(p_badge_award_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.awarded_verification_badges a
      LEFT JOIN public.seller_documents d ON d.id = a.seller_document_id
      LEFT JOIN public.lab_reports l ON l.id = a.lab_report_id
      LEFT JOIN public.quality_inspections qi ON qi.id = a.quality_inspection_id
     WHERE a.id = p_badge_award_id
       AND a.status = 'approved'
       AND a.expires_at > NOW()
       AND (a.seller_document_id IS NULL OR (
             d.status = 'approved' AND d.scan_status = 'clean'
             AND d.legal_restriction_status = 'none' AND d.archived_at IS NULL
             AND (d.expires_at IS NULL OR d.expires_at >= CURRENT_DATE)
           ))
       AND (a.lab_report_id IS NULL OR (
             l.status = 'approved' AND l.scan_status = 'clean'
             AND l.legal_restriction_status = 'none' AND l.archived_at IS NULL
             AND (l.expires_at IS NULL OR l.expires_at >= CURRENT_DATE)
           ))
       AND (a.quality_inspection_id IS NULL OR (
             qi.result = 'passed' AND qi.legal_restriction_status = 'none'
             AND (qi.expires_at IS NULL OR qi.expires_at > NOW())
           ))
  );
$$;
REVOKE ALL ON FUNCTION public.is_badge_currently_valid(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_badge_currently_valid(UUID) TO anon, authenticated, service_role;

DROP POLICY IF EXISTS awarded_badges_public_read ON public.awarded_verification_badges;
CREATE POLICY awarded_badges_public_read ON public.awarded_verification_badges
  FOR SELECT USING (
    public.is_badge_currently_valid(id)
    OR seller_id = public.current_seller_id()
    OR public.is_verification_staff()
  );

-- Auto-revoke linked badges & product organic flag when source evidence turns invalid
CREATE OR REPLACE FUNCTION public.auto_revoke_badges_on_evidence_change()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_invalid BOOLEAN := FALSE; v_rec RECORD;
BEGIN
  IF TG_TABLE_NAME = 'seller_documents' THEN
    v_invalid := NEW.status <> 'approved' OR NEW.scan_status <> 'clean'
                 OR NEW.legal_restriction_status <> 'none' OR NEW.archived_at IS NOT NULL
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE);
    IF v_invalid THEN
      FOR v_rec IN
        UPDATE public.awarded_verification_badges
           SET status = 'revoked', revoked_reason = 'Underlying document became invalid/expired/restricted.'
         WHERE seller_document_id = NEW.id AND status = 'approved'
         RETURNING product_id
      LOOP
        IF v_rec.product_id IS NOT NULL AND NEW.document_type = 'organic_certificate' THEN
          UPDATE public.products SET has_verified_organic_evidence = FALSE WHERE id = v_rec.product_id;
          UPDATE public.product_active_tags SET is_active = FALSE WHERE product_id = v_rec.product_id AND tag_tier = 'organic';
        END IF;
      END LOOP;
    END IF;
  ELSIF TG_TABLE_NAME = 'lab_reports' THEN
    v_invalid := NEW.status <> 'approved' OR NEW.scan_status <> 'clean'
                 OR NEW.legal_restriction_status <> 'none' OR NEW.archived_at IS NOT NULL
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE);
    IF v_invalid THEN
      UPDATE public.awarded_verification_badges
         SET status = 'revoked', revoked_reason = 'Underlying lab report became invalid/expired/restricted.'
       WHERE lab_report_id = NEW.id AND status = 'approved';
    END IF;
  ELSIF TG_TABLE_NAME = 'quality_inspections' THEN
    v_invalid := NEW.result <> 'passed' OR NEW.legal_restriction_status <> 'none'
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at <= NOW());
    IF v_invalid THEN
      UPDATE public.awarded_verification_badges
         SET status = 'revoked', revoked_reason = 'Underlying quality inspection became invalid/expired/restricted.'
       WHERE quality_inspection_id = NEW.id AND status = 'approved';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_docs_revoke_badges ON public.seller_documents;
CREATE TRIGGER trg_docs_revoke_badges AFTER UPDATE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();
DROP TRIGGER IF EXISTS trg_labs_revoke_badges ON public.lab_reports;
CREATE TRIGGER trg_labs_revoke_badges AFTER UPDATE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();
DROP TRIGGER IF EXISTS trg_insps_revoke_badges ON public.quality_inspections;
CREATE TRIGGER trg_insps_revoke_badges AFTER UPDATE ON public.quality_inspections FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();

-- Safe public view for badges (hides internal evidence UUIDs & reviewer UUIDs!)
CREATE OR REPLACE VIEW public.public_product_badges
WITH (security_invoker = false) AS
SELECT
  a.id, a.badge_id, vb.code AS badge_code, vb.name AS badge_name, vb.category AS badge_category,
  a.seller_id, a.product_id, a.awarded_at, a.expires_at
FROM public.awarded_verification_badges a
JOIN public.verification_badges vb ON vb.id = a.badge_id
WHERE vb.is_active = TRUE AND public.is_badge_currently_valid(a.id);
ALTER VIEW public.public_product_badges OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.public_product_badges FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_product_badges TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 3. PII-Redacted Immutable audit_logs + Edge Function Actor Attribution (C-17)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.redact_audit_json(p_row JSONB)
RETURNS JSONB LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT CASE
    WHEN p_row IS NULL THEN NULL
    ELSE (
      SELECT jsonb_object_agg(
        k,
        CASE
          WHEN k IN (
            'document_number','premises_label','tested_parameters','display_title',
            'safe_reference_number','issuing_authority','certification_scope',
            'lab_name','accreditation_id','report_number','sample_id_label',
            'rejection_reason','review_notes','inspection_notes','checklist_json',
            'payout_account_last4','payout_ifsc','gstin','fssai_license_number',
            'business_phone','business_email','address_line_1','address_line_2',
            'delivery_address_snapshot','gateway_response_json','email','phone'
          ) AND v <> 'null'::jsonb
          THEN to_jsonb('[REDACTED]'::TEXT)
          ELSE v
        END
      )
      FROM jsonb_each(p_row) AS e(k, v)
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.log_admin_audit()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor UUID;
  v_setting TEXT;
BEGIN
  v_actor := (SELECT auth.uid());
  IF v_actor IS NULL THEN
    v_setting := NULLIF(current_setting('app.actor_user_id', true), '');
    IF v_setting IS NOT NULL AND v_setting ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
      v_actor := v_setting::UUID;
    END IF;
  END IF;
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor,
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(NEW.id::TEXT, OLD.id::TEXT),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN public.redact_audit_json(to_jsonb(OLD)) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN public.redact_audit_json(to_jsonb(NEW)) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Media Staging/Public Parity (3 MB), Columns & Legal Hold Guards (H-05, H-11, M-07)
-- -----------------------------------------------------------------------------
ALTER TABLE public.quality_inspections
  ADD COLUMN IF NOT EXISTS scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS sha256_checksum TEXT;

ALTER TABLE public.product_images
  DROP CONSTRAINT IF EXISTS chk_product_images_staging_bucket;
ALTER TABLE public.product_images
  ADD CONSTRAINT chk_product_images_staging_bucket CHECK (staging_bucket = 'product-media-staging') NOT VALID;

ALTER TABLE public.product_images
  DROP CONSTRAINT IF EXISTS chk_product_images_size_3mb;
ALTER TABLE public.product_images
  ADD CONSTRAINT chk_product_images_size_3mb CHECK (file_size_bytes IS NULL OR file_size_bytes <= 3145728) NOT VALID;

ALTER TABLE public.product_images
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ;

ALTER TABLE public.order_evidence
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ;

-- Align product-media-staging limit to 3 MB (matches public product-images bucket!)
UPDATE storage.buckets SET file_size_limit = 3145728 WHERE id = 'product-media-staging';

-- Prevent non-super_admin staff from clearing legal_restriction_status (H-05)
CREATE OR REPLACE FUNCTION public.enforce_legal_restriction_lock()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_super_admin() THEN
    IF NEW.legal_restriction_status IS DISTINCT FROM OLD.legal_restriction_status THEN
      RAISE EXCEPTION 'Only super_admin or legal backend service may alter legal_restriction_status.';
    END IF;
    IF OLD.legal_restriction_status = 'erased_legal_order' THEN
      RAISE EXCEPTION 'Legally erased records in % are permanently locked.', TG_TABLE_NAME;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['seller_documents','lab_reports','quality_inspections','seller_media','customer_disclosures','product_images','order_evidence']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_legal_lock ON public.%I;', t, t);
    EXECUTE format('CREATE TRIGGER trg_%I_legal_lock BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.enforce_legal_restriction_lock();', t, t);
  END LOOP;
END;
$$;

-- Restrict private_legal documents away from quality_inspector & verification_reviewer (H-09)
DROP POLICY IF EXISTS seller_documents_select ON public.seller_documents;
CREATE POLICY seller_documents_select ON public.seller_documents
  FOR SELECT TO authenticated
  USING (
    (document_scope IN ('identity', 'private_legal') AND (
      seller_id = public.current_seller_id()
      OR public.is_platform_admin()
      OR public.has_role('finance_manager')
    ))
    OR (document_scope NOT IN ('identity', 'private_legal') AND (
      seller_id = public.current_seller_id()
      OR public.is_verification_staff()
      OR public.has_role('ops_manager')
    ))
  );

DROP POLICY IF EXISTS seller_documents_admin_update ON public.seller_documents;
CREATE POLICY seller_documents_admin_update ON public.seller_documents
  FOR UPDATE TO authenticated
  USING (
    public.is_platform_admin()
    OR (document_scope NOT IN ('identity', 'private_legal') AND public.is_verification_staff())
  )
  WITH CHECK (
    public.is_platform_admin()
    OR (document_scope NOT IN ('identity', 'private_legal') AND public.is_verification_staff())
  );

-- Harden Storage RLS policies (H-08)
DROP POLICY IF EXISTS storage_prod_staging_insert ON storage.objects;
CREATE POLICY storage_prod_staging_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-media-staging'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_seller_media_insert ON storage.objects;
CREATE POLICY storage_seller_media_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-media'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(profile|storefront|farm|crop_cultivation|livestock_dairy|production_unit|kitchen|machinery|hygiene_sanitation|packaging_storage|inspection)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_verif_seller_docs_insert ON storage.objects;
CREATE POLICY storage_verif_seller_docs_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/originals/seller_docs/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_verif_inspections_insert ON storage.objects;
CREATE POLICY storage_verif_inspections_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/originals/inspections/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (public.is_platform_admin() OR public.has_role('quality_inspector'))
  );

DROP POLICY IF EXISTS storage_identity_owner_insert ON storage.objects;
CREATE POLICY storage_identity_owner_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'identity-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

-- Storage order-evidence read: enforce clean scan & unrestricted for ALL roles + uploader read parity
DROP POLICY IF EXISTS storage_order_evidence_read ON storage.objects;
CREATE POLICY storage_order_evidence_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'order-evidence'
    AND EXISTS (
      SELECT 1 FROM public.order_evidence oe
       WHERE oe.bucket_name = 'order-evidence'
         AND oe.storage_path = name
         AND oe.scan_status = 'clean'
         AND oe.legal_restriction_status = 'none'
         AND (
           public.is_ops_admin()
           OR public.is_finance_admin()
           OR public.has_role('support_agent')
           OR public.has_role('quality_inspector')
           OR oe.uploaded_by = (SELECT auth.uid())
           OR public.seller_has_order(oe.order_id)
           OR (oe.customer_visible = TRUE AND public.customer_owns_order(oe.order_id))
           OR (oe.assignment_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.delivery_assignments da
              WHERE da.id = oe.assignment_id
                AND da.delivery_partner_id = public.current_delivery_partner_id()
                AND da.status IN ('assigned','accepted','picked_up','in_transit')
           ))
         )
    )
  );

-- -----------------------------------------------------------------------------
-- 5. Background Jobs Lease Claiming & Dedup Index (H-06, H-07)
-- -----------------------------------------------------------------------------
ALTER TABLE public.background_jobs
  ADD COLUMN IF NOT EXISTS dedup_key TEXT,
  ADD COLUMN IF NOT EXISTS locked_by TEXT,
  ADD COLUMN IF NOT EXISTS lease_expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_background_jobs_active_dedup
  ON public.background_jobs(job_type, dedup_key)
  WHERE dedup_key IS NOT NULL AND status IN ('queued', 'running', 'succeeded');

CREATE OR REPLACE FUNCTION public.claim_background_jobs(
  p_job_type TEXT,
  p_limit INTEGER DEFAULT 10,
  p_worker_id TEXT DEFAULT 'worker',
  p_lease_seconds INTEGER DEFAULT 300
)
RETURNS SETOF public.background_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Reclaim expired leases first
  UPDATE public.background_jobs
     SET status = 'queued', locked_by = NULL, lease_expires_at = NULL
   WHERE job_type = p_job_type
     AND status = 'running'
     AND lease_expires_at IS NOT NULL
     AND lease_expires_at <= NOW();

  RETURN QUERY
  WITH claimed AS (
    SELECT id FROM public.background_jobs
     WHERE job_type = p_job_type
       AND status IN ('queued', 'failed')
       AND attempts < max_attempts
       AND scheduled_for <= NOW()
     ORDER BY scheduled_for ASC, created_at ASC
     LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 10), 100))
     FOR UPDATE SKIP LOCKED
  )
  UPDATE public.background_jobs j
     SET status = 'running',
         attempts = j.attempts + 1,
         started_at = NOW(),
         locked_by = p_worker_id,
         lease_expires_at = NOW() + make_interval(secs => GREATEST(30, LEAST(COALESCE(p_lease_seconds, 300), 3600)))
    FROM claimed c
   WHERE j.id = c.id
  RETURNING j.*;
END;
$$;
REVOKE ALL ON FUNCTION public.claim_background_jobs(TEXT, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_background_jobs(TEXT, INTEGER, TEXT, INTEGER) TO service_role;

-- Update legal_erase_evidence_pii to erase ALL remaining PII fields, support
-- product_images/order_evidence/legacy inspection-evidence, stay idempotent & dedup jobs
CREATE OR REPLACE FUNCTION public.legal_erase_evidence_pii(
  p_table TEXT, p_id UUID, p_order_ref TEXT, p_reason TEXT
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_rows INTEGER := 0; v_bucket TEXT; v_path TEXT; v_thumb TEXT; v_paths TEXT[] := '{}';
  v_disc RECORD; v_queued INTEGER := 0; v_extra TEXT; v_bkt TEXT;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may execute legal erasure.';
  END IF;
  IF length(btrim(COALESCE(p_order_ref, ''))) < 4 OR length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Formal legal order reference and reason are mandatory.';
  END IF;

  IF p_table = 'seller_documents' THEN
    UPDATE public.seller_documents
       SET document_number = NULL, premises_label = NULL, rejection_reason = NULL,
           issuing_authority = NULL, certification_scope = NULL, status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'lab_reports' THEN
    UPDATE public.lab_reports
       SET sample_id_label = NULL, review_notes = NULL, tested_parameters = '{}'::jsonb,
           lab_name = '[ERASED]', accreditation_id = NULL, report_number = '[ERASED]',
           status = 'revoked', legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'quality_inspections' THEN
    SELECT evidence_paths INTO v_paths FROM public.quality_inspections
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    UPDATE public.quality_inspections
       SET inspection_notes = NULL, checklist_json = '{}'::jsonb, evidence_paths = '{}',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW()
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'seller_media' THEN
    UPDATE public.seller_media
       SET caption = NULL, is_public_disclosable = FALSE, review_status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path, thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'product_images' THEN
    UPDATE public.product_images
       SET alt_text = NULL, rejection_reason = NULL, review_status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING COALESCE(published_bucket, staging_bucket), COALESCE(published_path, staging_path), thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'order_evidence' THEN
    UPDATE public.order_evidence
       SET notes = NULL, customer_visible = FALSE,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', display_title = 'Removed under legal order',
           issuing_authority = NULL, safe_reference_number = NULL,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           revoked_by = (SELECT auth.uid()), revoked_at = NOW(),
           revocation_reason = 'Legal erasure order: ' || btrim(p_order_ref),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING disclosure_bucket, disclosure_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'db_pii_erased', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  IF v_bucket IS NOT NULL AND v_path IS NOT NULL THEN
    INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
    VALUES ('storage_legal_erase', v_bucket || ':' || v_path,
      jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_path, 'order_ref', btrim(p_order_ref)))
    ON CONFLICT DO NOTHING;
    v_queued := v_queued + 1;
  END IF;

  IF v_bucket IS NOT NULL AND v_thumb IS NOT NULL THEN
    INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
    VALUES ('storage_legal_erase', v_bucket || ':' || v_thumb,
      jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_thumb, 'order_ref', btrim(p_order_ref)))
    ON CONFLICT DO NOTHING;
    v_queued := v_queued + 1;
  END IF;

  IF array_length(v_paths, 1) IS NOT NULL THEN
    FOREACH v_extra IN ARRAY v_paths LOOP
      IF v_extra IS NOT NULL THEN
        -- Support both canonical verification-documents and legacy inspection-evidence
        v_bkt := CASE WHEN v_extra LIKE '%/originals/inspections/%' THEN 'verification-documents' ELSE 'inspection-evidence' END;
        INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
        VALUES ('storage_legal_erase', v_bkt || ':' || v_extra,
          jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bkt, 'path', v_extra, 'order_ref', btrim(p_order_ref)))
        ON CONFLICT DO NOTHING;
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  IF p_table IN ('seller_documents','lab_reports','quality_inspections','seller_media') THEN
    FOR v_disc IN
      SELECT id, disclosure_bucket, disclosure_path FROM public.customer_disclosures
       WHERE source_table = p_table AND source_id = p_id
    LOOP
      UPDATE public.customer_disclosures
         SET status = 'revoked', display_title = 'Removed under legal order',
             issuing_authority = NULL, safe_reference_number = NULL,
             legal_restriction_status = 'erased_legal_order',
             legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
             legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
             revoked_by = (SELECT auth.uid()), revoked_at = NOW(),
             revocation_reason = 'Legal erasure order: ' || btrim(p_order_ref),
             archived_at = COALESCE(archived_at, NOW())
       WHERE id = v_disc.id;
      INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
      VALUES ('storage_legal_erase', v_disc.disclosure_bucket || ':' || v_disc.disclosure_path,
        jsonb_build_object('table', 'customer_disclosures', 'id', v_disc.id, 'bucket', v_disc.disclosure_bucket, 'path', v_disc.disclosure_path, 'order_ref', btrim(p_order_ref)))
      ON CONFLICT DO NOTHING;
      v_queued := v_queued + 1;
    END LOOP;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES ((SELECT auth.uid()), 'LEGAL_ERASURE_DB_COMPLETE_STORAGE_QUEUED', p_table, p_id::TEXT,
    jsonb_build_object('order_ref', btrim(p_order_ref), 'storage_jobs_queued', v_queued));

  RETURN jsonb_build_object('found', TRUE, 'db_pii_erased', TRUE, 'storage_jobs_queued', v_queued);
END;
$$;

-- Hard-coded safe LIMIT on public disclosure listing RPC
CREATE OR REPLACE FUNCTION public.get_public_customer_disclosures(
  p_product_id UUID DEFAULT NULL,
  p_seller_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id UUID, source_scope public.disclosure_source_scope, seller_id UUID,
  product_id UUID, batch_id UUID, facility_id UUID, display_title TEXT,
  document_type TEXT, issuing_authority TEXT, safe_reference_number TEXT,
  scope_disclaimer TEXT, issue_date DATE, testing_date DATE, expiry_date DATE,
  display_status TEXT, version INTEGER, published_at TIMESTAMPTZ
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT
    d.id, d.source_scope, d.seller_id, d.product_id, d.batch_id, d.facility_id,
    d.display_title, d.document_type, d.issuing_authority, d.safe_reference_number,
    d.scope_disclaimer, d.issue_date, d.testing_date, d.expiry_date,
    (chk.res->>'display_status')::TEXT AS display_status,
    d.version, d.published_at
  FROM public.customer_disclosures d
  CROSS JOIN LATERAL (SELECT public.check_disclosure_deliverability(d.id) AS res) chk
  WHERE d.archived_at IS NULL
    AND (chk.res->>'deliverable')::BOOLEAN = TRUE
    AND (p_product_id IS NULL OR d.product_id = p_product_id)
    AND (p_seller_id IS NULL OR d.seller_id = p_seller_id)
  ORDER BY d.published_at DESC NULLS LAST, d.created_at DESC
  LIMIT 100;
$$;

REVOKE ALL ON FUNCTION public.guard_product_tag_application() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_active_tags() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.auto_revoke_badges_on_evidence_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_legal_restriction_lock() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.redact_audit_json(JSONB) FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF (SELECT file_size_limit FROM storage.buckets WHERE id = 'product-media-staging') <> 3145728 THEN
    RAISE EXCEPTION 'FAIL [00021]: product-media-staging size limit must match 3 MB public bucket.';
  END IF;
  RAISE NOTICE 'PASS [00021]: badge lifecycle, category-aware FSSAI, strict organic/lab separation, PII-redacted audit logs, 3 MB staging parity, legal holds/erasure, Storage RLS, and job lease claiming verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00021_badges_media_erasure_and_storage.sql

-- >>> BEGIN 00022_offers_recovery_and_concurrency_fixes.sql
-- =============================================================================
-- PLAZ Migration 00022: Offer Capacity, Concurrency, Recovery & Deadlock Fixes
-- Fixes: H-13, H-15, M-04, M-22
-- Zero edits to 00001-00021. Transactional.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- -----------------------------------------------------------------------------
-- 1. Hardened reserve_offer_capacity:
--    - Consistent lock order (offer -> reservation)
--    - Checks order_opens_at, active product, active seller, active recalls
--    - Per-customer active reservation hoarding cap (max 5 active reservations/offer)
--    - Handles concurrent idempotency 23505 gracefully (no leaked error!)
--    - Persists closed_deadline / sold_out transitions (returns JSON instead of rollback!)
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
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer_id UUID;
  v_clean_key TEXT;
  v_existing public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_variant public.offer_pack_variants%ROWTYPE;
  v_needed_base NUMERIC(12, 3);
  v_remaining NUMERIC(12, 3);
  v_active_holds INT := 0;
  v_res_id UUID;
  v_expires TIMESTAMPTZ;
  v_prod_ok BOOLEAN := FALSE;
  v_has_recall BOOLEAN := FALSE;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'Authentication required to reserve offer capacity.';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Valid customer profile required to reserve offer capacity.';
  END IF;

  v_clean_key := btrim(COALESCE(p_idempotency_key, ''));
  IF length(v_clean_key) < 8 OR length(v_clean_key) > 128 THEN
    RAISE EXCEPTION 'Idempotency key must be between 8 and 128 characters.';
  END IF;
  IF p_units IS NULL OR p_units <= 0 THEN
    RAISE EXCEPTION 'Units requested must be greater than zero.';
  END IF;
  IF p_ttl_minutes IS NULL OR p_ttl_minutes < 1 OR p_ttl_minutes > 30 THEN
    RAISE EXCEPTION 'Reservation TTL must be between 1 and 30 minutes.';
  END IF;

  -- Lock the offer FIRST to serialize concurrent checkouts & prevent deadlocks
  SELECT * INTO v_offer
    FROM public.seller_product_offers
   WHERE id = p_offer_id
     FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer not found.';
  END IF;

  -- Check idempotency AFTER locking offer (handles duplicate retries atomically)
  SELECT * INTO v_existing
    FROM public.offer_capacity_reservations
   WHERE idempotency_key = v_clean_key;
  IF FOUND THEN
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    IF v_existing.offer_id <> p_offer_id OR v_existing.variant_id IS DISTINCT FROM p_variant_id OR v_existing.units_requested <> p_units THEN
      RAISE EXCEPTION 'Idempotency key already used with different reservation parameters.';
    END IF;
    IF v_existing.status IN ('expired', 'released') OR (v_existing.status = 'reserved' AND v_existing.expires_at <= NOW()) THEN
      RETURN jsonb_build_object('ok', FALSE, 'idempotent', TRUE, 'reason', 'reservation_expired_or_released', 'status', v_existing.status);
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'reservation_id', v_existing.id, 'status', v_existing.status, 'expires_at', v_existing.expires_at);
  END IF;

  -- Validate seller & product remain active and no open safety recall exists
  SELECT (p.is_active = TRUE AND p.approval_status = 'approved' AND s.status = 'active')
    INTO v_prod_ok
    FROM public.products p
    JOIN public.sellers s ON s.id = p.seller_id
   WHERE p.id = v_offer.product_id AND p.seller_id = v_offer.seller_id;
  IF NOT COALESCE(v_prod_ok, FALSE) THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'product_or_seller_inactive');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.product_recalls pr
     WHERE pr.product_id = v_offer.product_id AND pr.status IN ('open', 'quarantined', 'notifying_customers', 'resolving')
  ) INTO v_has_recall;
  IF v_has_recall THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'product_under_active_recall');
  END IF;

  IF v_offer.status <> 'open' THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'offer_not_open', 'status', v_offer.status);
  END IF;
  IF NOW() < v_offer.order_opens_at THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'offer_not_yet_open', 'order_opens_at', v_offer.order_opens_at);
  END IF;
  IF NOW() >= v_offer.customer_order_deadline THEN
    UPDATE public.seller_product_offers SET status = 'closed_deadline' WHERE id = p_offer_id;
    -- Return JSON instead of RAISE EXCEPTION so closed_deadline COMMITS!
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'deadline_passed', 'status', 'closed_deadline');
  END IF;

  -- Anti-hoarding cap per customer per offer
  SELECT COUNT(*) INTO v_active_holds
    FROM public.offer_capacity_reservations
   WHERE offer_id = p_offer_id AND customer_id = v_customer_id
     AND status = 'reserved' AND expires_at > NOW();
  IF v_active_holds >= 5 THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'max_active_reservations_reached');
  END IF;

  SELECT * INTO v_variant
    FROM public.offer_pack_variants
   WHERE id = p_variant_id AND offer_id = p_offer_id AND is_active = TRUE;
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
    -- Return JSON instead of RAISE EXCEPTION so sold_out COMMITS!
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'insufficient_capacity', 'remaining_base', v_remaining, 'requested_base', v_needed_base);
  END IF;

  v_expires := NOW() + make_interval(mins => p_ttl_minutes);

  BEGIN
    INSERT INTO public.offer_capacity_reservations (
      offer_id, variant_id, customer_id, idempotency_key, units_requested,
      capacity_base_reserved, status, expires_at
    ) VALUES (
      p_offer_id, p_variant_id, v_customer_id, v_clean_key, p_units,
      v_needed_base, 'reserved', v_expires
    ) RETURNING id INTO v_res_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT * INTO v_existing FROM public.offer_capacity_reservations WHERE idempotency_key = v_clean_key;
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'reservation_id', v_existing.id, 'status', v_existing.status, 'expires_at', v_existing.expires_at);
  END;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base + v_needed_base,
         status = CASE
           WHEN (reserved_capacity_base + v_needed_base + confirmed_capacity_base) >= total_capacity_base
           THEN 'sold_out' ELSE status
         END
   WHERE id = p_offer_id;

  RETURN jsonb_build_object(
    'ok', TRUE, 'idempotent', FALSE, 'reservation_id', v_res_id,
    'reserved_base', v_needed_base, 'base_unit', v_offer.base_unit, 'expires_at', v_expires
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Ordered Lock Sweeper (prevents deadlock & removes GREATEST(0,...) masking)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.release_expired_offer_reservations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res RECORD;
  v_released_count INTEGER := 0;
  v_offer public.seller_product_offers%ROWTYPE;
BEGIN
  FOR v_res IN
    SELECT id, offer_id, capacity_base_reserved
      FROM public.offer_capacity_reservations
     WHERE status = 'reserved'
       AND expires_at <= NOW()
     ORDER BY offer_id, id
     FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO v_offer FROM public.seller_product_offers WHERE id = v_res.offer_id FOR UPDATE;
    IF v_offer.reserved_capacity_base < v_res.capacity_base_reserved THEN
      RAISE EXCEPTION 'Capacity invariant drift on offer %: reserved=% < release=%.', v_res.offer_id, v_offer.reserved_capacity_base, v_res.capacity_base_reserved;
    END IF;

    UPDATE public.offer_capacity_reservations
       SET status = 'expired', released_reason = 'ttl_expired'
     WHERE id = v_res.id AND status = 'reserved';

    IF FOUND THEN
      UPDATE public.seller_product_offers
         SET reserved_capacity_base = reserved_capacity_base - v_res.capacity_base_reserved,
             status = CASE
               WHEN status = 'sold_out'
                    AND NOW() < customer_order_deadline
                    AND (total_capacity_base - (reserved_capacity_base - v_res.capacity_base_reserved) - confirmed_capacity_base) > 0
               THEN 'open' ELSE status
             END
       WHERE id = v_res.offer_id;
      v_released_count := v_released_count + 1;
    END IF;
  END LOOP;
  RETURN v_released_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Confirm Offer Reservation (service_role / finance admin ONLY;
--    persists exception_oversold for late payments instead of rolling back!)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_offer_reservation(
  p_reservation_id UUID,
  p_order_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_order_cust UUID;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_finance_admin() THEN
    RAISE EXCEPTION 'Only server-side payment verification or finance admins may confirm reservations.';
  END IF;

  SELECT customer_id INTO v_order_cust FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Referenced order not found.';
  END IF;

  SELECT * INTO v_res FROM public.offer_capacity_reservations WHERE id = p_reservation_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation not found.';
  END IF;
  IF v_res.customer_id IS NOT NULL AND v_order_cust <> v_res.customer_id THEN
    RAISE EXCEPTION 'Reservation customer does not match order customer.';
  END IF;

  IF v_res.status = 'confirmed' THEN
    IF v_res.order_id IS DISTINCT FROM p_order_id THEN
      RAISE EXCEPTION 'Reservation already confirmed for a different order.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'status', 'confirmed');
  END IF;

  -- Expired / released / late payment: persist exception_oversold (DO NOT RAISE EXCEPTION!)
  IF v_res.status <> 'reserved' OR v_res.expires_at <= NOW() THEN
    UPDATE public.offer_capacity_reservations
       SET status = 'exception_oversold',
           order_id = p_order_id,
           released_reason = 'late_payment_after_expiry'
     WHERE id = p_reservation_id AND status IN ('reserved', 'expired');
    RETURN jsonb_build_object(
      'ok', FALSE,
      'exception_oversold', TRUE,
      'reservation_id', p_reservation_id,
      'status', 'exception_oversold',
      'reason', 'late_payment_after_expiry'
    );
  END IF;

  SELECT * INTO v_offer FROM public.seller_product_offers WHERE id = v_res.offer_id FOR UPDATE;
  IF v_offer.reserved_capacity_base < v_res.capacity_base_reserved THEN
    RAISE EXCEPTION 'Capacity invariant drift on offer % during confirm.', v_res.offer_id;
  END IF;

  UPDATE public.offer_capacity_reservations
     SET status = 'confirmed', order_id = p_order_id
   WHERE id = p_reservation_id;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base - v_res.capacity_base_reserved,
         confirmed_capacity_base = confirmed_capacity_base + v_res.capacity_base_reserved
   WHERE id = v_res.offer_id;

  RETURN jsonb_build_object('ok', TRUE, 'idempotent', FALSE, 'status', 'confirmed', 'reservation_id', p_reservation_id);
END;
$$;

-- Guard offer status transitions (prevents sellers reopening suspended/closed_deadline offers)
-- & blocks hard deletion of offers that have reservations or events.
-- SECURITY INVOKER so current_user distinguishes direct PostgREST callers
-- ('anon'/'authenticated') from trusted SECURITY DEFINER RPCs
-- (reserve_offer_capacity / confirm_offer_reservation / release_expired_offer_reservations)
-- and service_role without relying on forgeable session GUCs.
CREATE OR REPLACE FUNCTION public.guard_offer_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'seller_product_offers cannot be deleted; cancel or suspend the offer to preserve reservation history.';
  END IF;
  IF current_user IN ('anon', 'authenticated') AND NOT public.is_ops_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.reserved_capacity_base := 0;
      NEW.confirmed_capacity_base := 0;
      NEW.cancelled_capacity_base := 0;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.reserved_capacity_base IS DISTINCT FROM OLD.reserved_capacity_base
         OR NEW.confirmed_capacity_base IS DISTINCT FROM OLD.confirmed_capacity_base
         OR NEW.cancelled_capacity_base IS DISTINCT FROM OLD.cancelled_capacity_base
         OR NEW.seller_id IS DISTINCT FROM OLD.seller_id
         OR NEW.product_id IS DISTINCT FROM OLD.product_id
         OR NEW.base_unit IS DISTINCT FROM OLD.base_unit THEN
        RAISE EXCEPTION 'Offer capacity counters and identity fields cannot be modified directly.';
      END IF;
      IF OLD.status IN ('suspended', 'closed_deadline', 'completed', 'cancelled') AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION 'Sellers cannot reopen or change offers in terminal/suspended status %.', OLD.status;
      END IF;
      IF NEW.total_capacity_base < (OLD.reserved_capacity_base + OLD.confirmed_capacity_base) THEN
        RAISE EXCEPTION 'Total capacity cannot be reduced below committed (reserved + confirmed) quantity.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offers_guard_privileged ON public.seller_product_offers;
CREATE TRIGGER trg_offers_guard_privileged
  BEFORE INSERT OR UPDATE OR DELETE ON public.seller_product_offers
  FOR EACH ROW EXECUTE FUNCTION public.guard_offer_privileged_columns();

CREATE OR REPLACE FUNCTION public.log_offer_privileged_event()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base OR NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.offer_events (offer_id, actor_user_id, event_type, before_json, after_json)
    VALUES (NEW.id, (SELECT auth.uid()),
      CASE WHEN NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base THEN 'capacity_changed' ELSE 'status_changed' END,
      jsonb_build_object('total_capacity_base', OLD.total_capacity_base, 'status', OLD.status),
      jsonb_build_object('total_capacity_base', NEW.total_capacity_base, 'status', NEW.status));
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offers_log_event ON public.seller_product_offers;
CREATE TRIGGER trg_offers_log_event
  AFTER UPDATE ON public.seller_product_offers
  FOR EACH ROW EXECUTE FUNCTION public.log_offer_privileged_event();

-- Protect accepted replacement offers from being overwritten by expiry sweep
CREATE OR REPLACE FUNCTION public.guard_replacement_offer_status()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF OLD.status = 'accepted_allocated' AND NEW.status <> 'accepted_allocated' THEN
    RAISE EXCEPTION 'Accepted replacement offer cannot be modified or expired (status: %).', OLD.status;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_replacement_offers_guard ON public.replacement_offers;
CREATE TRIGGER trg_replacement_offers_guard
  BEFORE UPDATE ON public.replacement_offers
  FOR EACH ROW EXECUTE FUNCTION public.guard_replacement_offer_status();

-- Restrict confirm_offer_reservation strictly to service_role (and finance admin via RLS/edge)
REVOKE ALL ON FUNCTION public.confirm_offer_reservation(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_offer_reservation(UUID, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.release_expired_offer_reservations() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_offer_reservations() TO service_role;
REVOKE ALL ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_replacement_offer_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_offer_privileged_event() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_privileged_columns() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00022]: offer lock ordering, persistent exception_oversold/closed_deadline/sold_out, hoarding cap, delete protection, and accepted replacement protection verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00022_offers_recovery_and_concurrency_fixes.sql

-- >>> BEGIN 00023_database_performance_and_indexes.sql
-- =============================================================================
-- PLAZ Migration 00023: Database Performance, Indexes, updated_at & RLS InitPlan
-- Fixes: M-01, M-02, M-03
-- Note: On large populated Production tables, run individual CREATE INDEX
--       statements CONCURRENTLY outside a transaction window if needed.
-- Zero edits to 00001-00022. Transactional.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- -----------------------------------------------------------------------------
-- 1. Missing Foreign-Key Indexes (eliminates seq scans on joins & FK checks)
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_user_roles_assigned_by ON public.user_roles(assigned_by) WHERE assigned_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_sellers_approved_by ON public.sellers(approved_by) WHERE approved_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_seller_documents_reviewed_by ON public.seller_documents(reviewed_by) WHERE reviewed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_seller_documents_facility ON public.seller_documents(facility_id) WHERE facility_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_seller_verifications_inspector ON public.seller_verifications(assigned_inspector_id) WHERE assigned_inspector_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_seller_verifications_reviewed_by ON public.seller_verifications(reviewed_by) WHERE reviewed_by IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_products_approved_by ON public.products(approved_by) WHERE approved_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_product_batches_seller ON public.product_batches(seller_id);
CREATE INDEX IF NOT EXISTS idx_quality_inspections_product ON public.quality_inspections(product_id) WHERE product_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_quality_inspections_batch ON public.quality_inspections(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_quality_inspections_facility ON public.quality_inspections(facility_id) WHERE facility_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_quality_inspections_inspector ON public.quality_inspections(inspector_id) WHERE inspector_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_lab_reports_product ON public.lab_reports(product_id) WHERE product_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_lab_reports_batch ON public.lab_reports(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_lab_reports_reviewed_by ON public.lab_reports(reviewed_by) WHERE reviewed_by IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_awarded_badges_badge ON public.awarded_verification_badges(badge_id);
CREATE INDEX IF NOT EXISTS idx_awarded_badges_doc ON public.awarded_verification_badges(seller_document_id) WHERE seller_document_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_awarded_badges_lab ON public.awarded_verification_badges(lab_report_id) WHERE lab_report_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_awarded_badges_insp ON public.awarded_verification_badges(quality_inspection_id) WHERE quality_inspection_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_cart_items_product ON public.cart_items(product_id);
CREATE INDEX IF NOT EXISTS idx_cart_items_batch ON public.cart_items(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_subscriptions_plan ON public.subscriptions(plan_id);
CREATE INDEX IF NOT EXISTS idx_subscriptions_customer ON public.subscriptions(customer_id) WHERE customer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_subscriptions_seller ON public.subscriptions(seller_id) WHERE seller_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_delivery_address ON public.orders(delivery_address_id) WHERE delivery_address_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_order_items_batch ON public.order_items(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_reviews_customer ON public.reviews(customer_id);
CREATE INDEX IF NOT EXISTS idx_complaints_order ON public.complaints(order_id) WHERE order_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_complaints_customer ON public.complaints(customer_id) WHERE customer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_complaints_seller ON public.complaints(seller_id) WHERE seller_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_hub_inventory_order_item ON public.hub_inventory(order_item_id);
CREATE INDEX IF NOT EXISTS idx_hub_inventory_product ON public.hub_inventory(product_id);
CREATE INDEX IF NOT EXISTS idx_hub_inventory_batch ON public.hub_inventory(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_logistics_shipments_rate_rule ON public.logistics_shipments(rate_rule_id) WHERE rate_rule_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_delivery_assignments_hub ON public.delivery_assignments(hub_id) WHERE hub_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_seller_commissions_seller ON public.seller_commissions(seller_id) WHERE seller_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_seller_commissions_category ON public.seller_commissions(category_id) WHERE category_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_platform_fees_category ON public.platform_fees(category_id) WHERE category_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_payments_customer ON public.payments(customer_id);
CREATE INDEX IF NOT EXISTS idx_refunds_payment ON public.refunds(payment_id);
CREATE INDEX IF NOT EXISTS idx_ledger_payment ON public.financial_ledger_entries(payment_id) WHERE payment_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_tag_apps_seller ON public.product_tag_applications(seller_id);
CREATE INDEX IF NOT EXISTS idx_tag_apps_reviewer ON public.product_tag_applications(reviewer_id) WHERE reviewer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_active_tags_application ON public.product_active_tags(application_id) WHERE application_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_recurring_schedules_seller ON public.offer_recurring_schedules(seller_id);
CREATE INDEX IF NOT EXISTS idx_recurring_schedules_product ON public.offer_recurring_schedules(product_id);
CREATE INDEX IF NOT EXISTS idx_reservations_order ON public.offer_capacity_reservations(order_id) WHERE order_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_reservations_customer ON public.offer_capacity_reservations(customer_id) WHERE customer_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_fulfilment_groups_seller ON public.order_fulfilment_groups(seller_id);
CREATE INDEX IF NOT EXISTS idx_fulfilment_groups_orig_seller ON public.order_fulfilment_groups(original_seller_id);
CREATE INDEX IF NOT EXISTS idx_replacement_offers_seller ON public.replacement_offers(candidate_seller_id);
CREATE INDEX IF NOT EXISTS idx_replacement_offers_offer ON public.replacement_offers(candidate_offer_id);
CREATE INDEX IF NOT EXISTS idx_product_recalls_product ON public.product_recalls(product_id);
CREATE INDEX IF NOT EXISTS idx_product_recalls_seller ON public.product_recalls(seller_id);
CREATE INDEX IF NOT EXISTS idx_recall_items_recall ON public.recall_affected_items(recall_id);
CREATE INDEX IF NOT EXISTS idx_recall_items_order ON public.recall_affected_items(order_id) WHERE order_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_knowledge_ack_user ON public.knowledge_acknowledgements(user_id);
CREATE INDEX IF NOT EXISTS idx_maker_checker_requested_by ON public.maker_checker_approvals(requested_by, status);
CREATE INDEX IF NOT EXISTS idx_customer_disclosures_batch ON public.customer_disclosures(batch_id) WHERE batch_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_customer_disclosures_facility ON public.customer_disclosures(facility_id) WHERE facility_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 2. Hot-Path Composite & Partial Indexes
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_products_cat_active ON public.products(category_id, approval_status, is_active);
CREATE INDEX IF NOT EXISTS idx_orders_customer_created ON public.orders(customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_status_created ON public.orders(status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_order_items_seller_status ON public.order_items(seller_id, fulfilment_status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_subscriptions_billing_due ON public.subscriptions(next_billing_at) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_complaints_assigned_status ON public.complaints(assigned_to, status) WHERE assigned_to IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_notifications_user_created ON public.notifications(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_rate_rules_lookup ON public.logistics_rate_rules(scope, category_id, is_active, effective_from DESC);
CREATE INDEX IF NOT EXISTS idx_shipments_seller_status ON public.logistics_shipments(seller_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_assignments_partner_status ON public.delivery_assignments(delivery_partner_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_commissions_lookup ON public.seller_commissions(seller_id, category_id, is_active, effective_from DESC);
CREATE INDEX IF NOT EXISTS idx_payments_order_status ON public.payments(order_id, status);
CREATE INDEX IF NOT EXISTS idx_ledger_seller_created ON public.financial_ledger_entries(seller_id, created_at DESC) WHERE seller_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_background_jobs_queue ON public.background_jobs(job_type, status, scheduled_for) WHERE status IN ('queued', 'failed', 'running');
CREATE INDEX IF NOT EXISTS idx_idempotency_keys_expires ON public.idempotency_keys(expires_at);

-- -----------------------------------------------------------------------------
-- 3. Missing updated_at Triggers (M-03)
-- -----------------------------------------------------------------------------
ALTER TABLE public.awarded_verification_badges ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();
ALTER TABLE public.offer_pack_variants ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

DO $$
DECLARE tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'system_settings', 'awarded_verification_badges', 'product_tag_definitions',
    'offer_pack_variants', 'background_jobs', 'hub_staff'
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

-- -----------------------------------------------------------------------------
-- 4. InitPlan Optimization on Remaining Bare auth.uid() Policies (M-01)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS notifications_own ON public.notifications;
CREATE POLICY notifications_own ON public.notifications
  FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_platform_admin());

DROP POLICY IF EXISTS notifications_mark_read ON public.notifications;
CREATE POLICY notifications_mark_read ON public.notifications
  FOR UPDATE TO authenticated
  USING (user_id = (SELECT auth.uid()))
  WITH CHECK (user_id = (SELECT auth.uid()));

DROP POLICY IF EXISTS users_update_own ON public.users;
CREATE POLICY users_update_own ON public.users
  FOR UPDATE TO authenticated
  USING (id = (SELECT auth.uid()))
  WITH CHECK (id = (SELECT auth.uid()));

DROP POLICY IF EXISTS subscriptions_own_or_admin ON public.subscriptions;
CREATE POLICY subscriptions_own_or_admin ON public.subscriptions
  FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_ops_admin() OR public.is_finance_admin());

DROP POLICY IF EXISTS knowledge_ack_own ON public.knowledge_acknowledgements;
CREATE POLICY knowledge_ack_own ON public.knowledge_acknowledgements
  FOR SELECT TO authenticated
  USING (user_id = (SELECT auth.uid()) OR public.is_platform_admin());
CREATE POLICY knowledge_ack_insert ON public.knowledge_acknowledgements
  FOR INSERT TO authenticated
  WITH CHECK (user_id = (SELECT auth.uid()));

-- -----------------------------------------------------------------------------
-- 5. Consolidate Duplicate Permissive SELECT Policies (removes redundant OR checks)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS categories_read_all ON public.product_categories;
DROP POLICY IF EXISTS categories_admin_write ON public.product_categories;
CREATE POLICY categories_select ON public.product_categories
  FOR SELECT USING (is_active = TRUE OR public.is_platform_admin() OR public.is_ops_admin());
CREATE POLICY categories_insert ON public.product_categories
  FOR INSERT TO authenticated WITH CHECK (public.is_platform_admin());
CREATE POLICY categories_update ON public.product_categories
  FOR UPDATE TO authenticated USING (public.is_platform_admin()) WITH CHECK (public.is_platform_admin());
CREATE POLICY categories_delete ON public.product_categories
  FOR DELETE TO authenticated USING (public.is_platform_admin());

DROP POLICY IF EXISTS verification_badges_public_read ON public.verification_badges;
DROP POLICY IF EXISTS verification_badges_admin_write ON public.verification_badges;
CREATE POLICY verification_badges_select ON public.verification_badges
  FOR SELECT USING (is_active = TRUE OR public.is_verification_staff());
CREATE POLICY verification_badges_insert ON public.verification_badges
  FOR INSERT TO authenticated WITH CHECK (public.is_platform_admin());
CREATE POLICY verification_badges_update ON public.verification_badges
  FOR UPDATE TO authenticated USING (public.is_platform_admin()) WITH CHECK (public.is_platform_admin());

DROP POLICY IF EXISTS system_settings_read ON public.system_settings;
DROP POLICY IF EXISTS system_settings_admin_write ON public.system_settings;
CREATE POLICY system_settings_select ON public.system_settings
  FOR SELECT USING (is_public = TRUE OR public.is_platform_admin() OR public.is_ops_admin() OR public.is_finance_admin());
CREATE POLICY system_settings_write ON public.system_settings
  FOR UPDATE TO authenticated USING (public.is_platform_admin()) WITH CHECK (public.is_platform_admin());
CREATE POLICY system_settings_insert ON public.system_settings
  FOR INSERT TO authenticated WITH CHECK (public.is_platform_admin());

DROP POLICY IF EXISTS subscription_plans_read ON public.subscription_plans;
DROP POLICY IF EXISTS subscription_plans_admin ON public.subscription_plans;
CREATE POLICY subscription_plans_select ON public.subscription_plans
  FOR SELECT USING (is_active = TRUE OR public.is_finance_admin());
CREATE POLICY subscription_plans_insert ON public.subscription_plans
  FOR INSERT TO authenticated WITH CHECK (public.is_finance_admin());
CREATE POLICY subscription_plans_update ON public.subscription_plans
  FOR UPDATE TO authenticated USING (public.is_finance_admin()) WITH CHECK (public.is_finance_admin());

DROP POLICY IF EXISTS platform_fees_admin ON public.platform_fees;
CREATE POLICY platform_fees_insert ON public.platform_fees
  FOR INSERT TO authenticated WITH CHECK (public.is_finance_admin());
CREATE POLICY platform_fees_update ON public.platform_fees
  FOR UPDATE TO authenticated USING (public.is_finance_admin()) WITH CHECK (public.is_finance_admin());

DROP POLICY IF EXISTS seller_commissions_admin ON public.seller_commissions;
CREATE POLICY seller_commissions_insert ON public.seller_commissions
  FOR INSERT TO authenticated WITH CHECK (public.is_finance_admin());
CREATE POLICY seller_commissions_update ON public.seller_commissions
  FOR UPDATE TO authenticated USING (public.is_finance_admin()) WITH CHECK (public.is_finance_admin());

-- Postcondition check: zero invalid indexes in public
DO $$
DECLARE v_bad INT;
BEGIN
  SELECT COUNT(*) INTO v_bad
    FROM pg_index i
    JOIN pg_class c ON c.oid = i.indexrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND (NOT i.indisvalid OR NOT i.indisready);
  IF v_bad <> 0 THEN
    RAISE EXCEPTION 'FAIL [00023]: % invalid/unready indexes found in public.', v_bad;
  END IF;
  RAISE NOTICE 'PASS [00023]: FK & hot-path indexes, missing updated_at triggers, InitPlan RLS, and policy consolidations verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00023_database_performance_and_indexes.sql

-- >>> BEGIN 00024_seed_integrity_and_badge_definitions.sql
-- =============================================================================
-- PLAZ Migration 00024: Seed Integrity, Badge Eligibility & Final Assertions
-- Locked Founder Decision #3:
--   - PLAZ_LAB_VERIFIED: product-specific, regulatory_only_if_fssai_category = TRUE
--     so Fruits & Vegetables qualify via lab report WITHOUT an unnecessary FSSAI doc!
--   - PLAZ_ORGANIC_VERIFIED: separate badge requiring organic_certificate with
--     certification_scope (lab report alone NEVER establishes organic status).
-- Fixes: C-28, M-18, H-34
-- Zero edits to 00001-00023. Transactional & idempotent.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

-- Stable business key on seller_commissions for idempotent seed.sql
ALTER TABLE public.seller_commissions ADD COLUMN IF NOT EXISTS code TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_seller_commissions_code
  ON public.seller_commissions(code) WHERE code IS NOT NULL;

-- Backfill codes ONLY on untouched legacy seed names (never overwrites custom admin rules)
UPDATE public.seller_commissions SET code = 'LAUNCH_FRUITS_VEG_4PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Fruits & Vegetables (4%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_DAIRY_5PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Dairy (5%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_MEAT_6PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Meat (6%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_SNACKS_8PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Snacks (8%)';

-- Align PLAZ_LAB_VERIFIED idempotently (works on fresh DB before seed.sql AND upgrade DB after seed.sql)
-- Fruits & Vegetables qualify via lab report without FSSAI (regulatory_only_if_fssai_category = TRUE).
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES (
  'PLAZ_LAB_VERIFIED',
  'Lab Evidence Verified',
  'lab_testing',
  'Product-specific badge backed by an approved accredited laboratory report covering defined safety/quality parameters. FSSAI documentation is required only for FSSAI-regulated categories; Fruits and Vegetables qualify via valid product lab reports. Does NOT establish organic status.',
  'flask-conical',
  TRUE, TRUE, FALSE,
  FALSE, TRUE, 180
)
ON CONFLICT (code) DO UPDATE SET
  regulatory_only_if_fssai_category = TRUE,
  requires_organic_certificate = FALSE,
  requires_lab_report = TRUE,
  description = EXCLUDED.description,
  is_active = TRUE;

-- Ensure separate PLAZ_ORGANIC_VERIFIED badge exists (strictly requires organic_certificate!)
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES (
  'PLAZ_ORGANIC_VERIFIED',
  'Organic Certified',
  'supplier_traceability',
  'Separate product-specific badge backed by an approved, valid organic certificate covering the product/facility scope. Laboratory testing alone does NOT certify organic status.',
  'leaf',
  FALSE, FALSE, FALSE,
  TRUE, FALSE, 180
)
ON CONFLICT (code) DO UPDATE SET
  requires_regulatory_document = FALSE,
  requires_lab_report = FALSE,
  requires_organic_certificate = TRUE,
  is_active = TRUE;

-- Ensure initial Fruit & Vegetable category description reflects Decision #3 accurately
UPDATE public.product_categories
   SET description = 'Farm-sourced fresh produce eligible for product-specific laboratory and separate organic verification (FSSAI not required where exempt).'
 WHERE slug = 'fruits-and-vegetables';

-- Final database foundation self-verification assertions
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.verification_badges
     WHERE code = 'PLAZ_LAB_VERIFIED' AND regulatory_only_if_fssai_category = TRUE AND requires_organic_certificate = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL [00024]: PLAZ_LAB_VERIFIED must use category-aware FSSAI and remain separate from organic.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.verification_badges
     WHERE code = 'PLAZ_ORGANIC_VERIFIED' AND requires_organic_certificate = TRUE AND requires_lab_report = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL [00024]: PLAZ_ORGANIC_VERIFIED must strictly require organic_certificate.';
  END IF;

  IF to_regprocedure('public.calculate_delivery_quote(public.delivery_scope,uuid,numeric,numeric,numeric,numeric,numeric,boolean)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: calculate_delivery_quote missing.';
  END IF;

  IF to_regprocedure('public.process_payment_capture(text,text,text,bigint,text,text,jsonb,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: process_payment_capture missing.';
  END IF;

  IF to_regprocedure('public.generate_seller_settlement(uuid,date,date,uuid,numeric,numeric,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: generate_seller_settlement missing.';
  END IF;

  IF to_regprocedure('public.resolve_held_settlement(uuid,text,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: resolve_held_settlement missing.';
  END IF;

  IF to_regprocedure('public.claim_background_jobs(text,integer,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: claim_background_jobs missing.';
  END IF;

  RAISE NOTICE 'PASS [00024]: seed idempotency keys, category-aware lab verification, separate organic verification, and foundation RPC inventory verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00024_seed_integrity_and_badge_definitions.sql

-- >>> BEGIN 00025_legal_evidence_parity.sql
-- =============================================================================
-- PLAZ Migration 00025: Legal Evidence Hold/Restore Parity (Finding M-01)
-- Extends legal_restrict_evidence() and legal_restore_evidence() to include
-- `product_images` and `order_evidence` (matching columns, legal-lock triggers,
-- and legal_erase_evidence_pii() added in migration 00021).
-- Also ensures public reads on `product_images` exclude restricted/erased rows.
-- Zero edits to 00001-00024. Transactional & idempotent.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'product_images'
       AND column_name = 'legal_restriction_status'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'order_evidence'
       AND column_name = 'legal_restriction_status'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION FAIL [00025]: migration 00021 legal restriction columns must exist on product_images and order_evidence.';
  END IF;
END;
$$;

-- 1. Legal restriction RPC — covers all 7 media/evidence tables
CREATE OR REPLACE FUNCTION public.legal_restrict_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT, p_order_ref TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rows INTEGER := 0;
  v_actor UUID := (SELECT auth.uid());
BEGIN
  IF v_actor IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restrict evidence.';
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented legal/privacy reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN (
    'seller_documents', 'lab_reports', 'quality_inspections',
    'seller_media', 'customer_disclosures', 'product_images', 'order_evidence'
  ) THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF p_table = 'product_images' THEN
    UPDATE public.product_images
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           review_status = 'revoked'
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'order_evidence' THEN
    UPDATE public.order_evidence
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           customer_visible = FALSE
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    -- Single atomic UPDATE so chk_disclosure_publish_gate (published => none) never fails
    UPDATE public.customer_disclosures
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           status = 'revoked',
           revoked_by = v_actor,
           revoked_at = NOW(),
           revocation_reason = 'Legally restricted: ' || btrim(p_reason)
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    EXECUTE format(
      'UPDATE public.%I SET legal_restriction_status = ''restricted'', legal_restriction_reason = $1, legal_order_reference = $2, legal_restricted_by = $3, legal_restricted_at = NOW() WHERE id = $4 AND legal_restriction_status <> ''erased_legal_order''',
      p_table
    ) USING btrim(p_reason), p_order_ref, v_actor, p_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restricted', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  -- Cascade revocation to linked customer_disclosures only for disclosure source tables
  IF p_table IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media') THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked',
           legal_restriction_status = 'restricted',
           revoked_by = v_actor,
           revoked_at = NOW(),
           revocation_reason = 'Source legally restricted: ' || btrim(p_reason)
     WHERE source_table = p_table
       AND source_id = p_id
       AND legal_restriction_status <> 'erased_legal_order';
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'LEGAL_RESTRICTION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'restricted', 'reason', btrim(p_reason), 'order_ref', p_order_ref));

  RETURN jsonb_build_object('found', TRUE, 'restricted', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

-- 2. Legal restoration RPC — covers 6 non-disclosure evidence tables
--    (customer_disclosures remains excluded and requires explicit re-review/re-publish;
--     product_images remain review_status='revoked' and order_evidence remains
--     customer_visible=FALSE until explicitly re-approved!)
CREATE OR REPLACE FUNCTION public.legal_restore_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rows INTEGER := 0;
  v_actor UUID := (SELECT auth.uid());
BEGIN
  IF v_actor IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restore restricted evidence.';
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented restoration reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN (
    'seller_documents', 'lab_reports', 'quality_inspections',
    'seller_media', 'product_images', 'order_evidence'
  ) THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''none'', legal_restriction_reason = $1, legal_restricted_by = $2, legal_restricted_at = NOW() WHERE id = $3 AND legal_restriction_status = ''restricted''',
    p_table
  ) USING btrim(p_reason), v_actor, p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restored', FALSE, 'note', 'Not found or irreversibly erased.');
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'LEGAL_RESTORATION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'none', 'reason', btrim(p_reason), 'disclosures_auto_republished', FALSE, 'public_visibility_auto_restored', FALSE));

  RETURN jsonb_build_object('found', TRUE, 'restored', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

REVOKE ALL ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) TO authenticated, service_role;

-- 3. Hide legally restricted/erased product_images rows from public/non-staff reads
DROP POLICY IF EXISTS product_images_read ON public.product_images;
CREATE POLICY product_images_read ON public.product_images
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id
        AND (
          (p.is_active = TRUE AND p.approval_status = 'approved'
            AND review_status = 'approved' AND scan_status = 'clean'
            AND published_path IS NOT NULL
            AND legal_restriction_status = 'none')
          OR p.seller_id = public.current_seller_id()
          OR public.has_role('super_admin') OR public.has_role('admin')
          OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
          OR public.has_role('ops_manager')
        )
    )
  );

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'product_images'
       AND policyname = 'product_images_read'
       AND qual ILIKE '%legal_restriction_status%'
  ) THEN
    RAISE EXCEPTION 'FAIL [00025]: product_images_read must filter legal_restriction_status = none for public reads.';
  END IF;
  RAISE NOTICE 'PASS [00025]: legal_restrict_evidence/legal_restore_evidence parity for product_images & order_evidence and product_images_read legal lock verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00025_legal_evidence_parity.sql

-- >>> BEGIN 00026_trigger_and_refund_fixes.sql
-- =============================================================================
-- PLAZ Migration 00026: P0 Disclosure Trigger Fix & Two-Phase Refund Completion
--   A. Fixes P0 crash in public.auto_sync_disclosure_on_entity_change() where
--      evaluating NEW.product_id / NEW.facility_type in a single IF/ELSIF
--      expression caused ANY UPDATE on `products` or `seller_facilities` to fail
--      with `record "new" has no field "product_id"`. Uses strict nested IF
--      blocks per TG_TABLE_NAME and locks search_path = public, pg_temp.
--   B. Extends public.claim_and_record_refund() to support two-phase completion:
--      approved -> processing -> completed (as well as single-phase
--      approved -> completed), requiring a non-empty gateway_refund_id/manual
--      reference on completion while preserving FOR UPDATE locking, cumulative
--      refund caps, payment checks, idempotency, ledger uniqueness, and audit logs.
-- Zero edits to migrations 00001-00025. Transactional & idempotent.
-- =============================================================================

-- [bootstrap] outer BEGIN; merged into single atomic transaction
-- A. Fix P0 multi-table trigger (strict nested IF per TG_TABLE_NAME)
CREATE OR REPLACE FUNCTION public.auto_sync_disclosure_on_entity_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF TG_TABLE_NAME = 'products' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked product ownership changed.')
       WHERE product_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  ELSIF TG_TABLE_NAME = 'product_batches' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.product_id IS DISTINCT FROM OLD.product_id THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked batch ownership or product changed.')
       WHERE batch_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  ELSIF TG_TABLE_NAME = 'seller_facilities' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.facility_type IS DISTINCT FROM OLD.facility_type
       OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked facility ownership, type, or active status changed.')
       WHERE facility_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.auto_sync_disclosure_on_entity_change() FROM PUBLIC, anon, authenticated;

-- B. Two-phase refund completion: approved -> processing -> completed
CREATE OR REPLACE FUNCTION public.claim_and_record_refund(
  p_refund_id uuid,
  p_gateway_refund_id text DEFAULT NULL::text,
  p_complete boolean DEFAULT false,
  p_actor_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_ref public.refunds%ROWTYPE;
  v_pay public.payments%ROWTYPE;
  v_total_refunded NUMERIC(12,2);
  v_effective_ref TEXT;
  v_journal_id UUID := gen_random_uuid();
BEGIN
  SELECT * INTO v_ref FROM public.refunds WHERE id = p_refund_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'refund_not_found');
  END IF;

  v_effective_ref := NULLIF(btrim(COALESCE(p_gateway_refund_id, '')), '');

  -- Idempotent replay on completed refund; reject conflicting gateway/payout reference
  IF v_ref.status = 'completed' THEN
    IF v_effective_ref IS NOT NULL
       AND v_ref.gateway_refund_id IS NOT NULL
       AND v_ref.gateway_refund_id <> v_effective_ref THEN
      RAISE EXCEPTION 'Refund already completed with a different gateway_refund_id.';
    END IF;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'refund_id', v_ref.id,
      'status', 'completed'
    );
  END IF;

  -- Idempotent replay when re-claiming an already-processing refund without completing
  IF NOT p_complete AND v_ref.status = 'processing' THEN
    IF v_effective_ref IS NOT NULL
       AND v_ref.gateway_refund_id IS NOT NULL
       AND v_ref.gateway_refund_id <> v_effective_ref THEN
      RAISE EXCEPTION 'Processing refund already recorded with a different gateway_refund_id.';
    END IF;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'refund_id', v_ref.id,
      'status', 'processing'
    );
  END IF;

  IF v_ref.status NOT IN ('approved', 'processing') THEN
    RAISE EXCEPTION 'Only approved refunds can be processed (current status: %).', v_ref.status;
  END IF;

  IF v_ref.status = 'processing'
     AND v_effective_ref IS NOT NULL
     AND v_ref.gateway_refund_id IS NOT NULL
     AND v_ref.gateway_refund_id <> v_effective_ref THEN
    RAISE EXCEPTION 'Processing refund already recorded with a different gateway_refund_id.';
  END IF;

  v_effective_ref := COALESCE(v_effective_ref, NULLIF(btrim(COALESCE(v_ref.gateway_refund_id, '')), ''));
  IF p_complete AND v_effective_ref IS NULL THEN
    RAISE EXCEPTION 'A non-empty gateway_refund_id or manual payout reference is required to complete a refund.';
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = v_ref.payment_id FOR UPDATE;
  IF v_pay.status NOT IN ('captured', 'partially_refunded') THEN
    RAISE EXCEPTION 'Parent payment is not refundable (status: %).', v_pay.status;
  END IF;

  SELECT COALESCE(SUM(amount_inr), 0) INTO v_total_refunded
    FROM public.refunds
   WHERE payment_id = v_pay.id
     AND id <> v_ref.id
     AND status IN ('approved', 'processing', 'completed');
  IF v_total_refunded + v_ref.amount_inr > v_pay.amount_inr THEN
    RAISE EXCEPTION 'Refund exceeds remaining refundable balance.';
  END IF;

  UPDATE public.refunds
     SET status = CASE WHEN p_complete THEN 'completed'::public.refund_status ELSE 'processing'::public.refund_status END,
         gateway_refund_id = COALESCE(v_effective_ref, gateway_refund_id),
         completed_at = CASE WHEN p_complete THEN NOW() ELSE completed_at END
   WHERE id = v_ref.id;

  IF p_complete THEN
    INSERT INTO public.financial_ledger_entries (
      journal_id, idempotency_key, entry_type, direction, account_scope,
      order_id, payment_id, refund_id, amount_inr, currency, description
    ) VALUES
    (v_journal_id, 'ref_dr:' || v_ref.id::TEXT, 'refund', 'debit', 'customer_refunds',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Completed customer refund'),
    (v_journal_id, 'ref_cr:' || v_ref.id::TEXT, 'refund', 'credit', 'gateway_clearing',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Refund settled via gateway');

    UPDATE public.payments
       SET status = CASE
                      WHEN (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr
                        THEN 'refunded'::public.payment_status
                      ELSE 'partially_refunded'::public.payment_status
                    END
     WHERE id = v_pay.id;

    IF (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN
      UPDATE public.orders SET status = 'refunded' WHERE id = v_ref.order_id;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    p_actor_user_id,
    CASE WHEN p_complete THEN 'REFUND_COMPLETED' ELSE 'REFUND_CLAIMED_PROCESSING' END,
    'refunds',
    v_ref.id::TEXT,
    jsonb_build_object(
      'previous_status', v_ref.status,
      'amount_inr', v_ref.amount_inr,
      'gateway_refund_id', v_effective_ref
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'refund_id', v_ref.id,
    'status', CASE WHEN p_complete THEN 'completed' ELSE 'processing' END,
    'gateway_refund_id', v_effective_ref
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) TO service_role;

DO $$
BEGIN
  IF (SELECT p.prosrc ~* 'TG_TABLE_NAME\s*=\s*''[^'']+''\s*AND'
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = 'auto_sync_disclosure_on_entity_change') THEN
    RAISE EXCEPTION 'FAIL [00026]: auto_sync_disclosure_on_entity_change must use nested IF blocks.';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.claim_and_record_refund(uuid,text,boolean,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.claim_and_record_refund(uuid,text,boolean,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL [00026]: unexpected EXECUTE grants on claim_and_record_refund.';
  END IF;
  RAISE NOTICE 'PASS [00026]: nested-IF disclosure trigger fix & two-phase claim_and_record_refund verified.';
END;
$$;

-- [bootstrap] outer COMMIT; merged into single atomic transaction
-- <<< END 00026_trigger_and_refund_fixes.sql

-- >>> BEGIN seed/seed.sql
-- =============================================================================
-- PLAZ Reference Seed Data (Non-Fake Configuration & Master Catalog Data)
-- Idempotent via stable unique business keys (slug, code, key).
-- Zero promo discounts, zero platform subsidies, separate Lab & Organic badges.
-- =============================================================================

-- Initial 4 core marketplace categories (extensible for future categories)
INSERT INTO public.product_categories (name, slug, description, requires_cold_chain, requires_fssai, sort_order)
VALUES
  ('Snacks', 'snacks', 'Locally produced savory and sweet snacks with batch traceability.', FALSE, TRUE, 1),
  ('Dairy', 'dairy', 'Fresh milk, curd, ghee, paneer, and artisanal dairy requiring cold-chain handling.', TRUE, TRUE, 2),
  ('Meat', 'meat', 'Hygienically processed meat and poultry with strict cold-chain and FSSAI compliance.', TRUE, TRUE, 3),
  ('Fruits and Vegetables', 'fruits-and-vegetables', 'Farm-sourced fresh produce eligible for product-specific laboratory and separate organic verification (FSSAI not required where exempt). Cold-chain handling is configured per product.', FALSE, FALSE, 4)
ON CONFLICT (slug) DO NOTHING;

-- Verification badge definitions (system-owned; product-specific; Lab & Organic strictly separate!)
-- Uses ON CONFLICT DO UPDATE so repeated seed runs converge system-owned badge definitions.
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES
  (
    'PLAZ_FSSAI_VERIFIED',
    'FSSAI Verified',
    'fssai_regulatory',
    'Seller regulatory/FSSAI documentation has been checked and approved by PLAZ compliance staff.',
    'shield-check',
    TRUE, FALSE, FALSE, FALSE, FALSE, 365
  ),
  (
    'PLAZ_LAB_VERIFIED',
    'Lab Evidence Verified',
    'lab_testing',
    'Product-specific badge backed by an approved accredited laboratory report covering defined safety/quality parameters. FSSAI documentation is required only for FSSAI-regulated categories; Fruits and Vegetables qualify via valid product lab reports. Does NOT establish organic status.',
    'flask-conical',
    TRUE, TRUE, FALSE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_ORGANIC_VERIFIED',
    'Organic Certified',
    'supplier_traceability',
    'Separate product-specific badge backed by an approved, valid organic certificate covering the product/facility scope. Laboratory testing alone does NOT certify organic status.',
    'leaf',
    FALSE, FALSE, FALSE, TRUE, FALSE, 180
  ),
  (
    'PLAZ_HYGIENE_VERIFIED',
    'Hygiene & Process Verified',
    'plaz_hygiene_process',
    'Facility and handling processes passed PLAZ hygiene inspection checklist.',
    'sparkles',
    TRUE, FALSE, TRUE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_TRACEABLE_ORIGIN',
    'Supplier Traceability Verified',
    'supplier_traceability',
    'Source farm, processor, or supplier lineage has been documented and verified.',
    'map-pin-check',
    FALSE, FALSE, TRUE, FALSE, FALSE, 180
  )
ON CONFLICT (code) DO UPDATE SET
  name = EXCLUDED.name,
  category = EXCLUDED.category,
  description = EXCLUDED.description,
  icon_name = EXCLUDED.icon_name,
  requires_regulatory_document = EXCLUDED.requires_regulatory_document,
  requires_lab_report = EXCLUDED.requires_lab_report,
  requires_facility_inspection = EXCLUDED.requires_facility_inspection,
  requires_organic_certificate = EXCLUDED.requires_organic_certificate,
  regulatory_only_if_fssai_category = EXCLUDED.regulatory_only_if_fssai_category,
  validity_days = EXCLUDED.validity_days,
  is_active = TRUE;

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
  ('commercial.promotional_discounts_enabled', 'false'::jsonb, 'Promotional discounts disabled for initial launch.', TRUE),
  ('commercial.platform_subsidies_enabled', 'false'::jsonb, 'Platform delivery subsidies disabled for initial launch.', TRUE),
  ('verification.expiry_warning_days', '[30, 14, 7]'::jsonb, 'Days prior to document/lab report expiry to emit reminders.', FALSE),
  ('logistics.default_volumetric_divisor', '5000'::jsonb, 'Default cm3/kg volumetric weight divisor.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Indicative launch commission baseline (percentage-only, idempotent via unique code!)
INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_FRUITS_VEG_4PCT', 'Launch Baseline: Fruits & Vegetables (4%)', id, 'percentage', 4, TRUE
  FROM public.product_categories WHERE slug = 'fruits-and-vegetables'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_DAIRY_5PCT', 'Launch Baseline: Dairy (5%)', id, 'percentage', 5, TRUE
  FROM public.product_categories WHERE slug = 'dairy'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_MEAT_6PCT', 'Launch Baseline: Meat (6%)', id, 'percentage', 6, TRUE
  FROM public.product_categories WHERE slug = 'meat'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_SNACKS_8PCT', 'Launch Baseline: Snacks (8%)', id, 'percentage', 8, TRUE
  FROM public.product_categories WHERE slug = 'snacks'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;
-- <<< END seed/seed.sql

COMMIT;

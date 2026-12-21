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

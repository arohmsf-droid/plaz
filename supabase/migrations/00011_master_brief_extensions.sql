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

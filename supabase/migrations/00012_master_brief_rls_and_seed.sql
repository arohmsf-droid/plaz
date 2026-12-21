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

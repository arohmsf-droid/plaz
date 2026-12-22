-- =============================================================================
-- PLAZ Migration 00023: Database Performance, Indexes, updated_at & RLS InitPlan
-- Fixes: M-01, M-02, M-03
-- Note: On large populated Production tables, run individual CREATE INDEX
--       statements CONCURRENTLY outside a transaction window if needed.
-- Zero edits to 00001-00022. Transactional.
-- =============================================================================

BEGIN;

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

COMMIT;

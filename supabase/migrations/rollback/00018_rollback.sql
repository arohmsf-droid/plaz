-- =============================================================================
-- PLAZ Rollback Script for Migration 00018 (STANDALONE — NEVER IN bootstrap_all.sql)
-- WARNING: Restores pre-00018 policies/grants, which RE-OPENS the RBAC/privacy
-- findings fixed by 00018. Refuses to drop hub_staff if active rows exist.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.hub_staff') IS NOT NULL AND EXISTS (SELECT 1 FROM public.hub_staff) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00018]: public.hub_staff contains active rows; export/migrate before rollback.';
  END IF;
END;
$$;

DROP VIEW IF EXISTS public.seller_order_summary;
DROP VIEW IF EXISTS public.customer_shipment_summary;

DROP FUNCTION IF EXISTS public.calculate_delivery_quote(public.delivery_scope, UUID, NUMERIC, NUMERIC, NUMERIC, NUMERIC, NUMERIC, BOOLEAN);
DROP FUNCTION IF EXISTS public.get_offer_availability(UUID);

DROP TRIGGER IF EXISTS trg_delivery_assignments_guard ON public.delivery_assignments;
DROP FUNCTION IF EXISTS public.guard_delivery_assignment_columns();
DROP TRIGGER IF EXISTS trg_maker_checker_guard ON public.maker_checker_approvals;
DROP FUNCTION IF EXISTS public.guard_maker_checker_approvals();

ALTER TABLE public.knowledge_articles DROP CONSTRAINT IF EXISTS chk_knowledge_no_confidential_customer;

-- Restore pre-00018 broad is_admin()
CREATE OR REPLACE FUNCTION public.is_admin()
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.user_roles ur
     WHERE ur.user_id = auth.uid()
       AND ur.role IN ('super_admin','admin','ops_manager','hub_manager','quality_inspector','verification_reviewer','finance_manager','support_agent')
  );
$$;

-- Restore pre-00018 policies
DROP POLICY IF EXISTS user_roles_select_own_or_admin ON public.user_roles;
CREATE POLICY user_roles_select_own_or_admin ON public.user_roles FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS user_roles_manage_super_admin ON public.user_roles;
CREATE POLICY user_roles_manage_super_admin ON public.user_roles FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

DROP POLICY IF EXISTS sellers_read_owner_or_staff ON public.sellers;
DROP POLICY IF EXISTS sellers_anon_public_safe ON public.sellers;
CREATE POLICY sellers_public_read_active ON public.sellers FOR SELECT USING (status = 'active' OR user_id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS hubs_read_anon_safe ON public.collection_hubs;
DROP POLICY IF EXISTS hubs_read_staff ON public.collection_hubs;
CREATE POLICY hubs_read ON public.collection_hubs FOR SELECT USING (is_active = TRUE OR public.is_admin());

DROP POLICY IF EXISTS orders_read ON public.orders;
CREATE POLICY orders_read ON public.orders FOR SELECT USING (customer_id = public.current_customer_id() OR public.is_admin() OR public.seller_has_order(id));
DROP POLICY IF EXISTS orders_admin_manage ON public.orders;
CREATE POLICY orders_admin_manage ON public.orders FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS logistics_rules_read ON public.logistics_rate_rules;
CREATE POLICY logistics_rules_read ON public.logistics_rate_rules FOR SELECT USING (public.is_admin() OR auth.role() = 'authenticated');
DROP POLICY IF EXISTS logistics_rules_admin_write ON public.logistics_rate_rules;
CREATE POLICY logistics_rules_admin_write ON public.logistics_rate_rules FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

DROP POLICY IF EXISTS shipments_read ON public.logistics_shipments;
CREATE POLICY shipments_read ON public.logistics_shipments FOR SELECT USING (
  seller_id = public.current_seller_id() OR public.is_admin() OR public.partner_assigned_to_shipment(id) OR public.customer_owns_order(order_id)
);
DROP POLICY IF EXISTS shipments_admin_write ON public.logistics_shipments;
CREATE POLICY shipments_admin_write ON public.logistics_shipments FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('ops_manager'));

DROP POLICY IF EXISTS hub_inventory_admin_ops ON public.hub_inventory;
CREATE POLICY hub_inventory_admin_ops ON public.hub_inventory FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS delivery_assignments_read ON public.delivery_assignments;
CREATE POLICY delivery_assignments_read ON public.delivery_assignments FOR SELECT USING (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin());
DROP POLICY IF EXISTS delivery_assignments_partner_update ON public.delivery_assignments;
CREATE POLICY delivery_assignments_partner_update ON public.delivery_assignments FOR UPDATE USING (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin()) WITH CHECK (delivery_partner_id = public.current_delivery_partner_id() OR public.is_admin());

DROP POLICY IF EXISTS maker_checker_scoped_read ON public.maker_checker_approvals;
DROP POLICY IF EXISTS maker_checker_scoped_insert ON public.maker_checker_approvals;
DROP POLICY IF EXISTS maker_checker_scoped_update ON public.maker_checker_approvals;
CREATE POLICY maker_checker_admin_only ON public.maker_checker_approvals FOR ALL USING (public.is_admin());

DROP POLICY IF EXISTS seller_settlements_finance_insert ON public.seller_settlements;
DROP POLICY IF EXISTS seller_settlements_finance_update ON public.seller_settlements;
CREATE POLICY seller_settlements_finance_write ON public.seller_settlements FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

DROP POLICY IF EXISTS knowledge_read ON public.knowledge_articles;
CREATE POLICY knowledge_read ON public.knowledge_articles FOR SELECT USING (
  public.is_admin()
  OR (status = 'published' AND is_confidential_internal = FALSE AND (
    (auth.uid() IS NULL AND 'customer'::public.plaz_role = ANY(audience_roles))
    OR (auth.uid() IS NOT NULL AND EXISTS (SELECT 1 FROM public.user_roles ur WHERE ur.user_id = auth.uid() AND ur.role = ANY(audience_roles)))
  ))
);

-- Restore pre-00018 legacy is_admin() staff policies (00007/00012/00013)
DROP POLICY IF EXISTS seller_verifications_read ON public.seller_verifications;
CREATE POLICY seller_verifications_read ON public.seller_verifications FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS seller_verifications_admin_write ON public.seller_verifications;
CREATE POLICY seller_verifications_admin_write ON public.seller_verifications FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'));
DROP POLICY IF EXISTS categories_read_all ON public.product_categories;
CREATE POLICY categories_read_all ON public.product_categories FOR SELECT USING (is_active = TRUE OR public.is_admin());
DROP POLICY IF EXISTS products_read_active_or_owner ON public.products;
CREATE POLICY products_read_active_or_owner ON public.products FOR SELECT USING ((is_active = TRUE AND approval_status = 'approved') OR seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS products_seller_update ON public.products;
CREATE POLICY products_seller_update ON public.products FOR UPDATE USING (seller_id = public.current_seller_id() OR public.is_admin()) WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS inspections_read ON public.quality_inspections;
CREATE POLICY inspections_read ON public.quality_inspections FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS lab_reports_read ON public.lab_reports;
CREATE POLICY lab_reports_read ON public.lab_reports FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS verification_badges_public_read ON public.verification_badges;
CREATE POLICY verification_badges_public_read ON public.verification_badges FOR SELECT USING (is_active = TRUE OR public.is_admin());
DROP POLICY IF EXISTS seller_agreements_own_or_admin ON public.seller_agreements;
CREATE POLICY seller_agreements_own_or_admin ON public.seller_agreements FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS tag_defs_read ON public.product_tag_definitions;
CREATE POLICY tag_defs_read ON public.product_tag_definitions FOR SELECT USING (is_active = TRUE OR public.is_admin());
DROP POLICY IF EXISTS tag_apps_own_or_reviewer ON public.product_tag_applications;
CREATE POLICY tag_apps_own_or_reviewer ON public.product_tag_applications FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS active_tags_public_read ON public.product_active_tags;
CREATE POLICY active_tags_public_read ON public.product_active_tags FOR SELECT USING (is_active = TRUE OR public.is_admin());
DROP POLICY IF EXISTS tag_events_read ON public.product_tag_events;
CREATE POLICY tag_events_read ON public.product_tag_events FOR SELECT USING (public.is_admin() OR EXISTS (SELECT 1 FROM public.products p WHERE p.id = product_id AND p.seller_id = public.current_seller_id()));
DROP POLICY IF EXISTS recalls_admin_or_seller_read ON public.product_recalls;
CREATE POLICY recalls_admin_or_seller_read ON public.product_recalls FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS inventory_read ON public.inventory;
CREATE POLICY inventory_read ON public.inventory FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS inventory_manage ON public.inventory;
CREATE POLICY inventory_manage ON public.inventory FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin()) WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS product_batches_read ON public.product_batches;
CREATE POLICY product_batches_read ON public.product_batches FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS product_batches_manage ON public.product_batches;
CREATE POLICY product_batches_manage ON public.product_batches FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin()) WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS delivery_partners_own_or_admin ON public.delivery_partners;
CREATE POLICY delivery_partners_own_or_admin ON public.delivery_partners FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS recurring_schedules_own_or_admin ON public.offer_recurring_schedules;
CREATE POLICY recurring_schedules_own_or_admin ON public.offer_recurring_schedules FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin()) WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS offers_public_read_open ON public.seller_product_offers;
CREATE POLICY offers_public_read_open ON public.seller_product_offers FOR SELECT USING (status IN ('open', 'sold_out', 'scheduled') OR seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS offers_seller_write ON public.seller_product_offers;
CREATE POLICY offers_seller_write ON public.seller_product_offers FOR ALL USING (seller_id = public.current_seller_id() OR public.is_admin()) WITH CHECK (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants FOR SELECT USING (EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND (o.status IN ('open', 'sold_out', 'scheduled') OR o.seller_id = public.current_seller_id() OR public.is_admin())));
DROP POLICY IF EXISTS offer_variants_manage ON public.offer_pack_variants;
CREATE POLICY offer_variants_manage ON public.offer_pack_variants FOR ALL USING (EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND (o.seller_id = public.current_seller_id() OR public.is_admin())));
DROP POLICY IF EXISTS reservations_read ON public.offer_capacity_reservations;
CREATE POLICY reservations_read ON public.offer_capacity_reservations FOR SELECT USING (customer_id = public.current_customer_id() OR public.is_admin() OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id()));
DROP POLICY IF EXISTS offer_events_read ON public.offer_events;
CREATE POLICY offer_events_read ON public.offer_events FOR SELECT USING (public.is_admin() OR EXISTS (SELECT 1 FROM public.seller_product_offers o WHERE o.id = offer_id AND o.seller_id = public.current_seller_id()));
DROP POLICY IF EXISTS fulfilment_groups_read ON public.order_fulfilment_groups;
CREATE POLICY fulfilment_groups_read ON public.order_fulfilment_groups FOR SELECT USING (seller_id = public.current_seller_id() OR original_seller_id = public.current_seller_id() OR public.customer_owns_order(order_id) OR public.is_admin());
DROP POLICY IF EXISTS reminders_read ON public.seller_acceptance_reminders;
CREATE POLICY reminders_read ON public.seller_acceptance_reminders FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS replacement_offers_read ON public.replacement_offers;
CREATE POLICY replacement_offers_read ON public.replacement_offers FOR SELECT USING (candidate_seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS subscription_plans_read ON public.subscription_plans;
CREATE POLICY subscription_plans_read ON public.subscription_plans FOR SELECT USING (is_active = TRUE OR public.is_admin());
DROP POLICY IF EXISTS subscriptions_own_or_admin ON public.subscriptions;
CREATE POLICY subscriptions_own_or_admin ON public.subscriptions FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS subscription_orders_read ON public.subscription_orders;
CREATE POLICY subscription_orders_read ON public.subscription_orders FOR SELECT USING (public.is_admin() OR EXISTS (SELECT 1 FROM public.subscriptions s WHERE s.id = subscription_id AND s.user_id = auth.uid()));
DROP POLICY IF EXISTS reviews_read ON public.reviews;
CREATE POLICY reviews_read ON public.reviews FOR SELECT USING (is_visible = TRUE OR customer_id = public.current_customer_id() OR public.is_admin());
DROP POLICY IF EXISTS complaints_read ON public.complaints;
CREATE POLICY complaints_read ON public.complaints FOR SELECT USING (customer_id = public.current_customer_id() OR seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS complaints_create ON public.complaints;
CREATE POLICY complaints_create ON public.complaints FOR INSERT WITH CHECK (customer_id = public.current_customer_id() OR seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS complaints_admin_update ON public.complaints;
CREATE POLICY complaints_admin_update ON public.complaints FOR UPDATE USING (public.is_admin()) WITH CHECK (public.is_admin());

DROP POLICY IF EXISTS hub_staff_read ON public.hub_staff;
DROP POLICY IF EXISTS hub_staff_write ON public.hub_staff;

-- Restore remaining 00018-modified policies referencing narrowed helpers
DROP POLICY IF EXISTS users_select_own_or_admin ON public.users;
CREATE POLICY users_select_own_or_admin ON public.users FOR SELECT USING (id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS customers_own_or_admin ON public.customers;
CREATE POLICY customers_own_or_admin ON public.customers FOR ALL USING (user_id = auth.uid() OR public.is_admin()) WITH CHECK (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS customer_addresses_own_or_admin ON public.customer_addresses;
CREATE POLICY customer_addresses_own_or_admin ON public.customer_addresses FOR ALL USING (customer_id = public.current_customer_id() OR public.is_admin()) WITH CHECK (customer_id = public.current_customer_id() OR public.is_admin());
DROP POLICY IF EXISTS sellers_update_own_or_admin ON public.sellers;
CREATE POLICY sellers_update_own_or_admin ON public.sellers FOR UPDATE USING (user_id = auth.uid() OR public.is_admin()) WITH CHECK (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS sellers_insert_authenticated ON public.sellers;
CREATE POLICY sellers_insert_authenticated ON public.sellers FOR INSERT WITH CHECK (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS order_items_read ON public.order_items;
CREATE POLICY order_items_read ON public.order_items FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin() OR public.customer_owns_order(order_id));
DROP POLICY IF EXISTS payments_read ON public.payments;
CREATE POLICY payments_read ON public.payments FOR SELECT USING (customer_id = public.current_customer_id() OR public.is_admin());
DROP POLICY IF EXISTS refunds_read ON public.refunds;
CREATE POLICY refunds_read ON public.refunds FOR SELECT USING (public.is_admin() OR public.customer_owns_order(order_id));
DROP POLICY IF EXISTS seller_settlements_read ON public.seller_settlements;
CREATE POLICY seller_settlements_read ON public.seller_settlements FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS platform_fees_read ON public.platform_fees;
CREATE POLICY platform_fees_read ON public.platform_fees FOR SELECT USING (public.is_admin());
DROP POLICY IF EXISTS seller_commissions_read ON public.seller_commissions;
CREATE POLICY seller_commissions_read ON public.seller_commissions FOR SELECT USING (seller_id = public.current_seller_id() OR public.is_admin());
DROP POLICY IF EXISTS audit_logs_read_admin ON public.audit_logs;
CREATE POLICY audit_logs_read_admin ON public.audit_logs FOR SELECT USING (public.is_admin());
DROP POLICY IF EXISTS fulfilment_groups_admin_write ON public.order_fulfilment_groups;
CREATE POLICY fulfilment_groups_admin_write ON public.order_fulfilment_groups FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS recall_items_admin ON public.recall_affected_items;
CREATE POLICY recall_items_admin ON public.recall_affected_items FOR ALL USING (public.is_admin()) WITH CHECK (public.is_admin());
DROP POLICY IF EXISTS background_jobs_admin_only ON public.background_jobs;
CREATE POLICY background_jobs_admin_only ON public.background_jobs FOR ALL USING (public.is_admin());
DROP POLICY IF EXISTS ai_logs_admin_only ON public.ai_decision_logs;
CREATE POLICY ai_logs_admin_only ON public.ai_decision_logs FOR ALL USING (public.is_admin());

DROP FUNCTION IF EXISTS public.is_hub_manager_for(UUID);
DROP TABLE IF EXISTS public.hub_staff;

DROP FUNCTION IF EXISTS public.is_super_admin();
DROP FUNCTION IF EXISTS public.is_platform_admin();
DROP FUNCTION IF EXISTS public.is_ops_admin();
DROP FUNCTION IF EXISTS public.is_finance_admin();
DROP FUNCTION IF EXISTS public.is_verification_staff();
DROP FUNCTION IF EXISTS public.is_support_staff();

-- Restore 00017 public view security_invoker=true mode
CREATE OR REPLACE VIEW public.public_seller_profiles WITH (security_invoker = true) AS
SELECT id, business_name, slug, description, status, city, state, is_custom_pack_friendly, operating_hours_json
FROM public.sellers WHERE status = 'active';
CREATE OR REPLACE VIEW public.public_collection_hubs WITH (security_invoker = true) AS
SELECT id, code, name, hub_type, city, state, has_cold_storage, operating_hours_json, is_active
FROM public.collection_hubs WHERE is_active = TRUE;

-- Restore 00017 grants
GRANT SELECT (storage_path) ON TABLE public.product_images TO anon;
GRANT SELECT (seller_acceptance_deadline) ON TABLE public.seller_product_offers TO anon;
GRANT SELECT (sku) ON TABLE public.products TO anon;
GRANT DELETE ON TABLE public.seller_product_offers TO authenticated;
GRANT DELETE ON TABLE public.product_active_tags TO authenticated;
GRANT UPDATE ON TABLE public.knowledge_acknowledgements TO authenticated;
GRANT UPDATE, DELETE ON TABLE public.product_tag_events TO service_role;

COMMIT;

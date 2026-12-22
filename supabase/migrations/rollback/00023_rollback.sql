-- =============================================================================
-- PLAZ Rollback Script for Migration 00023 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops added indexes & updated_at triggers safely without affecting user data.
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_system_settings_updated_at ON public.system_settings;
DROP TRIGGER IF EXISTS trg_awarded_verification_badges_updated_at ON public.awarded_verification_badges;
DROP TRIGGER IF EXISTS trg_product_tag_definitions_updated_at ON public.product_tag_definitions;
DROP TRIGGER IF EXISTS trg_offer_pack_variants_updated_at ON public.offer_pack_variants;
DROP TRIGGER IF EXISTS trg_background_jobs_updated_at ON public.background_jobs;
DROP TRIGGER IF EXISTS trg_hub_staff_updated_at ON public.hub_staff;

DROP INDEX IF EXISTS idx_background_jobs_queue;
DROP INDEX IF EXISTS idx_idempotency_keys_expires;
DROP INDEX IF EXISTS idx_ledger_seller_created;
DROP INDEX IF EXISTS idx_payments_order_status;
DROP INDEX IF EXISTS idx_commissions_lookup;
DROP INDEX IF EXISTS idx_assignments_partner_status;
DROP INDEX IF EXISTS idx_shipments_seller_status;
DROP INDEX IF EXISTS idx_rate_rules_lookup;
DROP INDEX IF EXISTS idx_notifications_user_created;
DROP INDEX IF EXISTS idx_complaints_assigned_status;
DROP INDEX IF EXISTS idx_subscriptions_billing_due;
DROP INDEX IF EXISTS idx_order_items_seller_status;
DROP INDEX IF EXISTS idx_orders_status_created;
DROP INDEX IF EXISTS idx_orders_customer_created;
DROP INDEX IF EXISTS idx_products_cat_active;
DROP INDEX IF EXISTS idx_customer_disclosures_facility;
DROP INDEX IF EXISTS idx_customer_disclosures_batch;
DROP INDEX IF EXISTS idx_maker_checker_requested_by;
DROP INDEX IF EXISTS idx_knowledge_ack_user;
DROP INDEX IF EXISTS idx_recall_items_order;
DROP INDEX IF EXISTS idx_recall_items_recall;
DROP INDEX IF EXISTS idx_product_recalls_seller;
DROP INDEX IF EXISTS idx_product_recalls_product;
DROP INDEX IF EXISTS idx_replacement_offers_offer;
DROP INDEX IF EXISTS idx_replacement_offers_seller;
DROP INDEX IF EXISTS idx_fulfilment_groups_orig_seller;
DROP INDEX IF EXISTS idx_fulfilment_groups_seller;
DROP INDEX IF EXISTS idx_reservations_customer;
DROP INDEX IF EXISTS idx_reservations_order;
DROP INDEX IF EXISTS idx_recurring_schedules_product;
DROP INDEX IF EXISTS idx_recurring_schedules_seller;
DROP INDEX IF EXISTS idx_active_tags_application;
DROP INDEX IF EXISTS idx_tag_apps_reviewer;
DROP INDEX IF EXISTS idx_tag_apps_seller;
DROP INDEX IF EXISTS idx_ledger_payment;
DROP INDEX IF EXISTS idx_refunds_payment;
DROP INDEX IF EXISTS idx_payments_customer;
DROP INDEX IF EXISTS idx_platform_fees_category;
DROP INDEX IF EXISTS idx_seller_commissions_category;
DROP INDEX IF EXISTS idx_seller_commissions_seller;
DROP INDEX IF EXISTS idx_delivery_assignments_hub;
DROP INDEX IF EXISTS idx_logistics_shipments_rate_rule;
DROP INDEX IF EXISTS idx_hub_inventory_batch;
DROP INDEX IF EXISTS idx_hub_inventory_product;
DROP INDEX IF EXISTS idx_hub_inventory_order_item;
DROP INDEX IF EXISTS idx_complaints_seller;
DROP INDEX IF EXISTS idx_complaints_customer;
DROP INDEX IF EXISTS idx_complaints_order;
DROP INDEX IF EXISTS idx_reviews_customer;
DROP INDEX IF EXISTS idx_order_items_batch;
DROP INDEX IF EXISTS idx_orders_delivery_address;
DROP INDEX IF EXISTS idx_subscriptions_seller;
DROP INDEX IF EXISTS idx_subscriptions_customer;
DROP INDEX IF EXISTS idx_subscriptions_plan;
DROP INDEX IF EXISTS idx_cart_items_batch;
DROP INDEX IF EXISTS idx_cart_items_product;
DROP INDEX IF EXISTS idx_awarded_badges_insp;
DROP INDEX IF EXISTS idx_awarded_badges_lab;
DROP INDEX IF EXISTS idx_awarded_badges_doc;
DROP INDEX IF EXISTS idx_awarded_badges_badge;
DROP INDEX IF EXISTS idx_lab_reports_reviewed_by;
DROP INDEX IF EXISTS idx_lab_reports_batch;
DROP INDEX IF EXISTS idx_lab_reports_product;
DROP INDEX IF EXISTS idx_quality_inspections_inspector;
DROP INDEX IF EXISTS idx_quality_inspections_facility;
DROP INDEX IF EXISTS idx_quality_inspections_batch;
DROP INDEX IF EXISTS idx_quality_inspections_product;
DROP INDEX IF EXISTS idx_product_batches_seller;
DROP INDEX IF EXISTS idx_products_approved_by;
DROP INDEX IF EXISTS idx_seller_verifications_reviewed_by;
DROP INDEX IF EXISTS idx_seller_verifications_inspector;
DROP INDEX IF EXISTS idx_seller_documents_facility;
DROP INDEX IF EXISTS idx_seller_documents_reviewed_by;
DROP INDEX IF EXISTS idx_sellers_approved_by;
DROP INDEX IF EXISTS idx_user_roles_assigned_by;

-- Restore pre-00023 policies replaced/consolidated by 00023
DROP POLICY IF EXISTS notifications_own ON public.notifications;
CREATE POLICY notifications_own ON public.notifications FOR SELECT USING (user_id = auth.uid() OR public.is_admin());
DROP POLICY IF EXISTS notifications_mark_read ON public.notifications;
CREATE POLICY notifications_mark_read ON public.notifications FOR UPDATE USING (user_id = auth.uid()) WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS users_update_own ON public.users;
CREATE POLICY users_update_own ON public.users FOR UPDATE USING (id = auth.uid()) WITH CHECK (id = auth.uid());
DROP POLICY IF EXISTS subscriptions_own_or_admin ON public.subscriptions;
CREATE POLICY subscriptions_own_or_admin ON public.subscriptions FOR SELECT USING (user_id = (SELECT auth.uid()) OR public.is_ops_admin() OR public.is_support_staff() OR public.is_finance_admin());
DROP POLICY IF EXISTS knowledge_ack_insert ON public.knowledge_acknowledgements;
DROP POLICY IF EXISTS knowledge_ack_own ON public.knowledge_acknowledgements;
CREATE POLICY knowledge_ack_own ON public.knowledge_acknowledgements FOR ALL USING (user_id = auth.uid() OR public.is_admin()) WITH CHECK (user_id = auth.uid() OR public.is_admin());

DROP POLICY IF EXISTS categories_select ON public.product_categories;
DROP POLICY IF EXISTS categories_insert ON public.product_categories;
DROP POLICY IF EXISTS categories_update ON public.product_categories;
DROP POLICY IF EXISTS categories_delete ON public.product_categories;
CREATE POLICY categories_read_all ON public.product_categories FOR SELECT USING (is_active = TRUE OR public.is_ops_admin() OR public.is_verification_staff());
CREATE POLICY categories_admin_write ON public.product_categories FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

DROP POLICY IF EXISTS verification_badges_select ON public.verification_badges;
DROP POLICY IF EXISTS verification_badges_insert ON public.verification_badges;
DROP POLICY IF EXISTS verification_badges_update ON public.verification_badges;
CREATE POLICY verification_badges_public_read ON public.verification_badges FOR SELECT USING (is_active = TRUE OR public.is_verification_staff());
CREATE POLICY verification_badges_admin_write ON public.verification_badges FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

DROP POLICY IF EXISTS system_settings_select ON public.system_settings;
DROP POLICY IF EXISTS system_settings_write ON public.system_settings;
DROP POLICY IF EXISTS system_settings_insert ON public.system_settings;
CREATE POLICY system_settings_read ON public.system_settings FOR SELECT USING (is_public = TRUE OR public.is_admin());
CREATE POLICY system_settings_admin_write ON public.system_settings FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin'));

DROP POLICY IF EXISTS subscription_plans_select ON public.subscription_plans;
DROP POLICY IF EXISTS subscription_plans_insert ON public.subscription_plans;
DROP POLICY IF EXISTS subscription_plans_update ON public.subscription_plans;
CREATE POLICY subscription_plans_read ON public.subscription_plans FOR SELECT USING (is_active = TRUE OR public.is_ops_admin() OR public.is_finance_admin());
CREATE POLICY subscription_plans_admin ON public.subscription_plans FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

DROP POLICY IF EXISTS platform_fees_insert ON public.platform_fees;
DROP POLICY IF EXISTS platform_fees_update ON public.platform_fees;
CREATE POLICY platform_fees_admin ON public.platform_fees FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

DROP POLICY IF EXISTS seller_commissions_insert ON public.seller_commissions;
DROP POLICY IF EXISTS seller_commissions_update ON public.seller_commissions;
CREATE POLICY seller_commissions_admin ON public.seller_commissions FOR ALL USING (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')) WITH CHECK (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager'));

COMMIT;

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

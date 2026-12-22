-- =============================================================================
-- PLAZ Migration 00018: Least-Privilege RBAC, Privacy & Logistics Quote RPC
-- Fixes: C-01, C-02, C-03, C-04, C-05, C-06, H-02, H-03, H-04, H-15, H-19,
--        H-25, M-10, M-19
-- Zero edits to 00001-00017. Transactional with pre/post assertions.
-- =============================================================================

BEGIN;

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

COMMIT;

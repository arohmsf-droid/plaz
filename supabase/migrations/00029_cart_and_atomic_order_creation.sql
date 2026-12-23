-- =============================================================================
-- PLAZ Migration 00029: Customer Cart & Atomic Standard Order Creation
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Locked Batch C Business Rules:
--   1. Delivery charges: FAIL CLOSED (active logistics_rate_rules required).
--   2. Seller eligibility: ACTIVE SELLERS ONLY (sellers.status = 'active').
--   3. Standard inventory: INVENTORY RECORD MANDATORY; atomic reserved_quantity hold.
--   4. Customer platform fees: FAIL CLOSED (active platform_fees rule required).
--   5. Pre-order / batch-order: OUT OF SCOPE (standard orders only; batch_id NULL).
--   6. Zero promotional discounts & zero platform subsidies (Decision #1).
--   7. Zero trust for browser-submitted prices, GST, fees, totals, or customer_id.
--
-- Hardening included before Staging:
--   A. Consistent per-customer advisory lock ('plaz_cart:' || customer_id) across
--      cart_add_item(), cart_update_item_qty(), cart_remove_item(),
--      create_order_from_cart(), AND guard_cart_items_lock() trigger (blocks
--      phantom inserts even from direct PostgREST writes to public.cart_items).
--   B. Exact snapshotted cart_item_id deletion on checkout (preserves any items
--      not in the checkout snapshot).
--   C. Proportional seller_delivery_share_inr allocation across each seller's
--      order items by line_subtotal_inr (deterministic residual on final item;
--      exact to the paise, strictly non-negative, zero double-counting).
-- =============================================================================

BEGIN;

-- 1. Tighten cart_items_own RLS policy to authenticated with explicit WITH CHECK
DROP POLICY IF EXISTS cart_items_own ON public.cart_items;
CREATE POLICY cart_items_own ON public.cart_items
  FOR ALL
  TO authenticated
  USING (
    EXISTS (
      SELECT 1
        FROM public.carts c
       WHERE c.id = cart_items.cart_id
         AND (c.customer_id = public.current_customer_id() OR public.is_admin())
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1
        FROM public.carts c
       WHERE c.id = cart_items.cart_id
         AND (c.customer_id = public.current_customer_id() OR public.is_admin())
    )
  );

-- 2. Trigger safety net: serialize EVERY cart_items mutation (including direct API writes)
--    with the exact same per-customer advisory lock used by create_order_from_cart().
CREATE OR REPLACE FUNCTION public.guard_cart_items_lock()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cart_id     UUID := COALESCE(NEW.cart_id, OLD.cart_id);
  v_customer_id UUID;
BEGIN
  SELECT customer_id INTO v_customer_id
    FROM public.carts
   WHERE id = v_cart_id
   FOR UPDATE;

  IF v_customer_id IS NOT NULL THEN
    PERFORM pg_advisory_xact_lock(
      hashtextextended('plaz_cart:' || v_customer_id::TEXT, 0)
    );
  END IF;

  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_cart_items_lock() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_cart_items_lock ON public.cart_items;
CREATE TRIGGER trg_cart_items_lock
  BEFORE INSERT OR UPDATE OR DELETE ON public.cart_items
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_cart_items_lock();

-- 3. Authenticated Cart Mutation RPCs (consistent advisory lock + carts FOR UPDATE)
CREATE OR REPLACE FUNCTION public.cart_add_item(
  p_product_id UUID,
  p_quantity   INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor       UUID := (SELECT auth.uid());
  v_customer_id UUID;
  v_cart_id     UUID;
  v_existing_id UUID;
  v_existing_q  INTEGER;
  v_next_q      INTEGER;
  v_item_id     UUID;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer profile not found for this account.' USING ERRCODE = '42501';
  END IF;
  IF p_product_id IS NULL THEN
    RAISE EXCEPTION 'Product ID is required.' USING ERRCODE = '22004';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 OR p_quantity > 999 THEN
    RAISE EXCEPTION 'Quantity must be a whole number between 1 and 999.' USING ERRCODE = '22023';
  END IF;

  -- Serialize against checkout and other cart mutations for this customer
  PERFORM pg_advisory_xact_lock(
    hashtextextended('plaz_cart:' || v_customer_id::TEXT, 0)
  );

  INSERT INTO public.carts (customer_id)
  VALUES (v_customer_id)
  ON CONFLICT (customer_id) DO NOTHING;

  SELECT id INTO v_cart_id
    FROM public.carts
   WHERE customer_id = v_customer_id
   FOR UPDATE;

  IF NOT EXISTS (
    SELECT 1
      FROM public.products p
     WHERE p.id = p_product_id
       AND p.approval_status = 'approved'::public.verification_status
       AND p.lifecycle_status = 'published'::public.product_lifecycle_status
       AND p.is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Product is not approved or currently inactive.' USING ERRCODE = 'P0001';
  END IF;

  SELECT id, quantity INTO v_existing_id, v_existing_q
    FROM public.cart_items
   WHERE cart_id = v_cart_id
     AND product_id = p_product_id
     AND batch_id IS NULL
   FOR UPDATE;

  IF v_existing_id IS NOT NULL THEN
    v_next_q := LEAST(999, v_existing_q + p_quantity);
    UPDATE public.cart_items
       SET quantity = v_next_q
     WHERE id = v_existing_id
    RETURNING id INTO v_item_id;
  ELSE
    v_next_q := p_quantity;
    INSERT INTO public.cart_items (cart_id, product_id, batch_id, quantity)
    VALUES (v_cart_id, p_product_id, NULL, v_next_q)
    RETURNING id INTO v_item_id;
  END IF;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'cart_id', v_cart_id,
    'cart_item_id', v_item_id,
    'quantity', v_next_q
  );
END;
$$;
REVOKE ALL ON FUNCTION public.cart_add_item(UUID, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cart_add_item(UUID, INTEGER) TO authenticated;

CREATE OR REPLACE FUNCTION public.cart_update_item_qty(
  p_cart_item_id UUID,
  p_quantity     INTEGER
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor       UUID := (SELECT auth.uid());
  v_customer_id UUID;
  v_cart_id     UUID;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer profile not found for this account.' USING ERRCODE = '42501';
  END IF;
  IF p_cart_item_id IS NULL THEN
    RAISE EXCEPTION 'Cart item ID is required.' USING ERRCODE = '22004';
  END IF;
  IF p_quantity IS NULL OR p_quantity <= 0 OR p_quantity > 999 THEN
    RAISE EXCEPTION 'Quantity must be a whole number between 1 and 999.' USING ERRCODE = '22023';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('plaz_cart:' || v_customer_id::TEXT, 0)
  );

  SELECT id INTO v_cart_id
    FROM public.carts
   WHERE customer_id = v_customer_id
   FOR UPDATE;

  IF v_cart_id IS NULL THEN
    RAISE EXCEPTION 'Cart item not found or access denied.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.cart_items
     SET quantity = p_quantity
   WHERE id = p_cart_item_id
     AND cart_id = v_cart_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cart item not found or access denied.' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'cart_item_id', p_cart_item_id,
    'quantity', p_quantity
  );
END;
$$;
REVOKE ALL ON FUNCTION public.cart_update_item_qty(UUID, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cart_update_item_qty(UUID, INTEGER) TO authenticated;

CREATE OR REPLACE FUNCTION public.cart_remove_item(
  p_cart_item_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor       UUID := (SELECT auth.uid());
  v_customer_id UUID;
  v_cart_id     UUID;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Customer profile not found for this account.' USING ERRCODE = '42501';
  END IF;
  IF p_cart_item_id IS NULL THEN
    RAISE EXCEPTION 'Cart item ID is required.' USING ERRCODE = '22004';
  END IF;

  PERFORM pg_advisory_xact_lock(
    hashtextextended('plaz_cart:' || v_customer_id::TEXT, 0)
  );

  SELECT id INTO v_cart_id
    FROM public.carts
   WHERE customer_id = v_customer_id
   FOR UPDATE;

  IF v_cart_id IS NULL THEN
    RAISE EXCEPTION 'Cart item not found or access denied.' USING ERRCODE = 'P0002';
  END IF;

  DELETE FROM public.cart_items
   WHERE id = p_cart_item_id
     AND cart_id = v_cart_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cart item not found or access denied.' USING ERRCODE = 'P0002';
  END IF;

  RETURN jsonb_build_object('ok', TRUE, 'removed', TRUE, 'cart_item_id', p_cart_item_id);
END;
$$;
REVOKE ALL ON FUNCTION public.cart_remove_item(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.cart_remove_item(UUID) TO authenticated;

-- 4. Internal helper for server-side cart financial calculation (not exposed to API roles)
CREATE OR REPLACE FUNCTION public._compute_cart_checkout_plan(
  p_customer_id         UUID,
  p_delivery_address_id UUID,
  p_order_type          public.order_type
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cart_id         UUID;
  v_addr            public.customer_addresses%ROWTYPE;
  v_fee_rule        public.platform_fees%ROWTYPE;
  v_item_count      INT := 0;
  v_subtotal        NUMERIC(12, 2) := 0;
  v_total_tax       NUMERIC(12, 2) := 0;
  v_platform_fee    NUMERIC(12, 2) := 0;
  v_total_delivery  NUMERIC(12, 2) := 0;
  v_grand_total     NUMERIC(12, 2) := 0;
  v_seller_groups   JSONB := '[]'::jsonb;
  v_line_items      JSONB := '[]'::jsonb;
  v_rec             RECORD;
  v_srec            RECORD;
  v_scope           public.delivery_scope;
  v_quote           JSONB;
  v_rule            public.logistics_rate_rules%ROWTYPE;
  v_gross_del       NUMERIC(12, 2);
  v_seller_share    NUMERIC(12, 2);
  v_cust_del        NUMERIC(12, 2);
  v_vol_wt          NUMERIC(10, 3);
  v_chg_wt          NUMERIC(10, 3);
  v_comm_rule       public.seller_commissions%ROWTYPE;
  v_comm_inr        NUMERIC(12, 2);
  v_line_sub        NUMERIC(12, 2);
  v_line_tax        NUMERIC(12, 2);
  v_has_recall      BOOLEAN;
  v_net_stock       INT;
BEGIN
  IF p_order_type IS NULL OR p_order_type <> 'standard'::public.order_type THEN
    RAISE EXCEPTION 'Only standard orders are supported in this checkout flow (pre-order and batch orders are out of scope).'
      USING ERRCODE = '22023';
  END IF;

  IF p_delivery_address_id IS NULL THEN
    RAISE EXCEPTION 'Delivery address is required.'
      USING ERRCODE = '22004';
  END IF;

  SELECT * INTO v_addr
    FROM public.customer_addresses
   WHERE id = p_delivery_address_id
     AND customer_id = p_customer_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery address not found or access denied.'
      USING ERRCODE = 'P0002';
  END IF;

  SELECT id INTO v_cart_id
    FROM public.carts
   WHERE customer_id = p_customer_id;

  IF v_cart_id IS NULL THEN
    RAISE EXCEPTION 'Your cart is empty.'
      USING ERRCODE = 'P0001';
  END IF;

  SELECT COUNT(*) INTO v_item_count
    FROM public.cart_items
   WHERE cart_id = v_cart_id;

  IF v_item_count = 0 THEN
    RAISE EXCEPTION 'Your cart is empty.'
      USING ERRCODE = 'P0001';
  END IF;

  FOR v_rec IN
    SELECT
      ci.id AS cart_item_id,
      ci.product_id,
      ci.batch_id,
      ci.quantity,
      p.seller_id,
      p.category_id,
      p.name AS product_name,
      p.sku,
      p.base_price_inr,
      p.tax_rate_percent,
      p.net_weight_kg,
      p.requires_cold_chain,
      p.approval_status,
      p.lifecycle_status,
      p.is_active,
      s.status AS seller_status,
      s.city AS seller_city,
      s.state AS seller_state,
      inv.id AS inventory_id,
      inv.available_quantity,
      inv.reserved_quantity
    FROM public.cart_items ci
    JOIN public.products p ON p.id = ci.product_id
    JOIN public.sellers s ON s.id = p.seller_id
    LEFT JOIN public.inventory inv
      ON inv.product_id = p.id
     AND inv.seller_id = p.seller_id
    WHERE ci.cart_id = v_cart_id
    ORDER BY ci.product_id ASC, ci.id ASC
  LOOP
    IF v_rec.batch_id IS NOT NULL THEN
      RAISE EXCEPTION 'Batch or pre-order cart items are not supported in standard checkout (product: %).', v_rec.product_name
        USING ERRCODE = '22023';
    END IF;
    IF v_rec.quantity IS NULL OR v_rec.quantity <= 0 THEN
      RAISE EXCEPTION 'Invalid quantity for product %.', v_rec.product_name
        USING ERRCODE = '22023';
    END IF;
    IF v_rec.approval_status <> 'approved'::public.verification_status
       OR v_rec.lifecycle_status <> 'published'::public.product_lifecycle_status
       OR v_rec.is_active IS NOT TRUE THEN
      RAISE EXCEPTION 'Product "%" is not approved or currently inactive.', v_rec.product_name
        USING ERRCODE = 'P0001';
    END IF;
    IF v_rec.seller_status <> 'active'::public.account_status THEN
      RAISE EXCEPTION 'Seller for product "%" is not currently active.', v_rec.product_name
        USING ERRCODE = 'P0001';
    END IF;

    SELECT EXISTS (
      SELECT 1
        FROM public.product_recalls pr
       WHERE pr.product_id = v_rec.product_id
         AND pr.status IN ('open', 'quarantined', 'notifying_customers', 'resolving')
    ) INTO v_has_recall;
    IF v_has_recall THEN
      RAISE EXCEPTION 'Product "%" is under an active safety recall.', v_rec.product_name
        USING ERRCODE = 'P0001';
    END IF;

    IF v_rec.inventory_id IS NULL THEN
      RAISE EXCEPTION 'Inventory record is missing for product "%".', v_rec.product_name
        USING ERRCODE = 'P0001';
    END IF;

    v_net_stock := v_rec.available_quantity - v_rec.reserved_quantity;
    IF v_net_stock < v_rec.quantity THEN
      RAISE EXCEPTION 'Insufficient stock for product "%": available %, requested %.',
        v_rec.product_name, GREATEST(0, v_net_stock), v_rec.quantity
        USING ERRCODE = 'P0001';
    END IF;

    v_line_sub := round(v_rec.base_price_inr * v_rec.quantity, 2);
    v_line_tax := round((v_line_sub * v_rec.tax_rate_percent) / 100.0, 2);

    v_comm_inr := 0;
    SELECT * INTO v_comm_rule
      FROM public.seller_commissions sc
     WHERE sc.is_active = TRUE
       AND sc.effective_from <= NOW()
       AND (sc.effective_until IS NULL OR sc.effective_until > NOW())
       AND (sc.seller_id = v_rec.seller_id OR sc.seller_id IS NULL)
       AND (sc.category_id = v_rec.category_id OR sc.category_id IS NULL)
     ORDER BY
       (sc.seller_id IS NOT NULL) DESC,
       (sc.category_id IS NOT NULL) DESC,
       sc.effective_from DESC
     LIMIT 1;
    IF FOUND THEN
      v_comm_inr := CASE
        WHEN v_comm_rule.commission_type = 'fixed'::public.fee_type THEN round(v_comm_rule.value, 2)
        ELSE round((v_line_sub * v_comm_rule.value) / 100.0, 2)
      END;
    END IF;

    v_subtotal := round(v_subtotal + v_line_sub, 2);
    v_total_tax := round(v_total_tax + v_line_tax, 2);

    v_line_items := v_line_items || jsonb_build_array(
      jsonb_build_object(
        'cart_item_id', v_rec.cart_item_id,
        'product_id', v_rec.product_id,
        'seller_id', v_rec.seller_id,
        'inventory_id', v_rec.inventory_id,
        'product_name', v_rec.product_name,
        'sku', v_rec.sku,
        'unit_price_inr', round(v_rec.base_price_inr, 2),
        'tax_rate_percent', v_rec.tax_rate_percent,
        'quantity', v_rec.quantity,
        'line_subtotal_inr', v_line_sub,
        'tax_inr', v_line_tax,
        'commission_inr', GREATEST(0, v_comm_inr),
        'seller_delivery_share_inr', 0
      )
    );
  END LOOP;

  -- Fail closed: active customer platform fee rule is mandatory
  SELECT * INTO v_fee_rule
    FROM public.platform_fees pf
   WHERE pf.target = 'customer'::public.fee_target
     AND pf.is_active = TRUE
     AND pf.effective_from <= NOW()
     AND (pf.effective_until IS NULL OR pf.effective_until > NOW())
   ORDER BY (pf.category_id IS NULL) DESC, pf.effective_from DESC
   LIMIT 1;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'No active customer platform fee rule configured.'
      USING ERRCODE = 'P0001';
  END IF;

  v_platform_fee := CASE
    WHEN v_fee_rule.fee_type = 'fixed'::public.fee_type THEN v_fee_rule.value
    ELSE (v_subtotal * v_fee_rule.value) / 100.0
  END;
  v_platform_fee := GREATEST(v_platform_fee, v_fee_rule.min_fee_inr);
  IF v_fee_rule.max_fee_inr IS NOT NULL THEN
    v_platform_fee := LEAST(v_platform_fee, v_fee_rule.max_fee_inr);
  END IF;
  v_platform_fee := round(v_platform_fee, 2);

  -- Multi-seller delivery calculation: one quote per seller fulfilment group
  FOR v_srec IN
    SELECT
      p.seller_id,
      s.city AS seller_city,
      s.state AS seller_state,
      round(SUM(p.net_weight_kg * ci.quantity), 3) AS total_weight_kg,
      round(SUM(p.base_price_inr * ci.quantity), 2) AS seller_subtotal_inr,
      COUNT(*)::INT AS seller_item_count,
      bool_or(p.requires_cold_chain) AS requires_cold_chain
    FROM public.cart_items ci
    JOIN public.products p ON p.id = ci.product_id
    JOIN public.sellers s ON s.id = p.seller_id
    WHERE ci.cart_id = v_cart_id
    GROUP BY p.seller_id, s.city, s.state
    ORDER BY p.seller_id ASC
  LOOP
    IF lower(btrim(COALESCE(v_srec.seller_state, ''))) <> lower(btrim(COALESCE(v_addr.state, ''))) THEN
      v_scope := 'interstate'::public.delivery_scope;
    ELSIF lower(btrim(COALESCE(v_srec.seller_city, ''))) <> lower(btrim(COALESCE(v_addr.city, ''))) THEN
      v_scope := 'same_state'::public.delivery_scope;
    ELSE
      v_scope := 'same_city'::public.delivery_scope;
    END IF;

    v_quote := public.calculate_delivery_quote(
      v_scope, NULL, v_srec.total_weight_kg, NULL, NULL, NULL, 0, v_srec.requires_cold_chain
    );
    v_cust_del := round((v_quote->>'customer_delivery_charge_inr')::NUMERIC, 2);

    SELECT * INTO v_rule
      FROM public.logistics_rate_rules r
     WHERE r.scope = v_scope
       AND r.is_active = TRUE
       AND r.effective_from <= NOW()
       AND (r.effective_until IS NULL OR r.effective_until > NOW())
       AND r.category_id IS NULL
     ORDER BY r.effective_from DESC
     LIMIT 1;
    v_vol_wt := 0;
    v_chg_wt := GREATEST(round(v_srec.total_weight_kg, 3), v_vol_wt);
    v_gross_del := round(
      v_rule.base_fee_inr
      + (v_chg_wt * v_rule.per_kg_rate_inr)
      + v_rule.hub_handling_fee_inr
      + v_rule.last_mile_base_fee_inr
      + (CASE WHEN v_srec.requires_cold_chain THEN v_rule.cold_chain_surcharge_inr ELSE 0 END),
      2
    );
    v_gross_del := GREATEST(v_gross_del, v_rule.min_charge_inr);
    IF v_rule.max_charge_inr IS NOT NULL THEN
      v_gross_del := LEAST(v_gross_del, v_rule.max_charge_inr);
    END IF;
    v_seller_share := round(v_gross_del * v_rule.seller_share_ratio, 2);

    v_total_delivery := round(v_total_delivery + v_cust_del, 2);
    v_seller_groups := v_seller_groups || jsonb_build_array(
      jsonb_build_object(
        'seller_id', v_srec.seller_id,
        'scope', v_scope,
        'weight_kg', v_srec.total_weight_kg,
        'seller_subtotal_inr', v_srec.seller_subtotal_inr,
        'seller_item_count', v_srec.seller_item_count,
        'requires_cold_chain', v_srec.requires_cold_chain,
        'customer_delivery_charge_inr', v_cust_del,
        'seller_delivery_share_inr', v_seller_share
      )
    );
  END LOOP;

  v_grand_total := round(v_subtotal + v_platform_fee + v_total_delivery + v_total_tax, 2);

  RETURN jsonb_build_object(
    'cart_id', v_cart_id,
    'delivery_address_id', v_addr.id,
    'delivery_address_snapshot', jsonb_build_object(
      'label', v_addr.label,
      'recipient_name', v_addr.recipient_name,
      'recipient_phone', v_addr.recipient_phone,
      'address_line_1', v_addr.address_line_1,
      'address_line_2', v_addr.address_line_2,
      'city', v_addr.city,
      'state', v_addr.state,
      'postal_code', v_addr.postal_code
    ),
    'currency', 'INR',
    'items_subtotal_inr', v_subtotal,
    'discount_inr', 0,
    'platform_subsidy_inr', 0,
    'customer_platform_fee_inr', v_platform_fee,
    'customer_delivery_charge_inr', v_total_delivery,
    'tax_inr', v_total_tax,
    'grand_total_inr', v_grand_total,
    'seller_groups', v_seller_groups,
    'items', v_line_items
  );
END;
$$;
REVOKE ALL ON FUNCTION public._compute_cart_checkout_plan(UUID, UUID, public.order_type) FROM PUBLIC, anon, authenticated;

-- 5. Read-only server-calculated checkout summary for authenticated customer
CREATE OR REPLACE FUNCTION public.preview_cart_checkout(
  p_delivery_address_id UUID,
  p_order_type          public.order_type DEFAULT 'standard'
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor         UUID := (SELECT auth.uid());
  v_customer_id   UUID;
  v_plan          JSONB;
  v_public_groups JSONB;
  v_public_items  JSONB;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated customer profile not found.' USING ERRCODE = '42501';
  END IF;

  v_plan := public._compute_cart_checkout_plan(v_customer_id, p_delivery_address_id, p_order_type);

  SELECT COALESCE(jsonb_agg(g - 'seller_delivery_share_inr'), '[]'::jsonb)
    INTO v_public_groups
    FROM jsonb_array_elements(v_plan->'seller_groups') g;

  SELECT COALESCE(jsonb_agg(i - 'commission_inr' - 'seller_delivery_share_inr' - 'inventory_id'), '[]'::jsonb)
    INTO v_public_items
    FROM jsonb_array_elements(v_plan->'items') i;

  RETURN jsonb_build_object(
    'currency', v_plan->'currency',
    'items_subtotal_inr', v_plan->'items_subtotal_inr',
    'discount_inr', 0,
    'customer_platform_fee_inr', v_plan->'customer_platform_fee_inr',
    'customer_delivery_charge_inr', v_plan->'customer_delivery_charge_inr',
    'tax_inr', v_plan->'tax_inr',
    'grand_total_inr', v_plan->'grand_total_inr',
    'seller_groups', v_public_groups,
    'items', v_public_items
  );
END;
$$;
REVOKE ALL ON FUNCTION public.preview_cart_checkout(UUID, public.order_type) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.preview_cart_checkout(UUID, public.order_type) TO authenticated;

-- 6. Atomic Order Creation RPC (unified cart lock, snapshotted deletion, proportional delivery share)
CREATE OR REPLACE FUNCTION public.create_order_from_cart(
  p_delivery_address_id          UUID,
  p_idempotency_key              TEXT,
  p_order_type                   public.order_type DEFAULT 'standard',
  p_allow_equivalent_replacement BOOLEAN DEFAULT FALSE,
  p_notes                        TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor             UUID := (SELECT auth.uid());
  v_customer_id       UUID;
  v_clean_key         TEXT := btrim(COALESCE(p_idempotency_key, ''));
  v_idem              public.idempotency_keys%ROWTYPE;
  v_cart_id           UUID;
  v_plan              JSONB;
  v_order_id          UUID;
  v_order_number      TEXT;
  v_item              JSONB;
  v_group             JSONB;
  v_snapshot_item_ids UUID[] := ARRAY[]::UUID[];
  v_seller_key        TEXT;
  v_seller_total_del  NUMERIC(12, 2);
  v_seller_sub        NUMERIC(12, 2);
  v_seller_cnt        INT;
  v_idx_map           JSONB := '{}'::jsonb;
  v_rem_map           JSONB := '{}'::jsonb;
  v_cur_idx           INT;
  v_cur_rem           NUMERIC(12, 2);
  v_item_sub          NUMERIC(12, 2);
  v_del_share         NUMERIC(12, 2);
  v_audit_items       JSONB := '[]'::jsonb;
  v_response          JSONB;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required to create an order.' USING ERRCODE = '42501';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated customer profile not found.' USING ERRCODE = '42501';
  END IF;
  IF length(v_clean_key) < 8 OR length(v_clean_key) > 128 THEN
    RAISE EXCEPTION 'Idempotency key must be between 8 and 128 characters.' USING ERRCODE = '22023';
  END IF;

  -- Unified lock key shared with cart_add_item / cart_update_item_qty / cart_remove_item / guard_cart_items_lock
  PERFORM pg_advisory_xact_lock(
    hashtextextended('plaz_cart:' || v_customer_id::TEXT, 0)
  );

  SELECT * INTO v_idem
    FROM public.idempotency_keys
   WHERE key = v_clean_key
   FOR UPDATE;

  IF FOUND THEN
    IF v_idem.actor_user_id IS DISTINCT FROM v_actor THEN
      RAISE EXCEPTION 'Idempotency key conflict.' USING ERRCODE = '42501';
    END IF;
    IF v_idem.scope <> 'create_order_from_cart' THEN
      RAISE EXCEPTION 'Idempotency key already used for a different operation.' USING ERRCODE = '22023';
    END IF;
    IF v_idem.expires_at > NOW() AND v_idem.response_json IS NOT NULL THEN
      RETURN v_idem.response_json || jsonb_build_object('idempotent', TRUE);
    END IF;
    DELETE FROM public.idempotency_keys WHERE key = v_clean_key;
  END IF;

  -- Lock parent cart row and existing cart_items before computing snapshot
  SELECT id INTO v_cart_id
    FROM public.carts
   WHERE customer_id = v_customer_id
   FOR UPDATE;

  IF v_cart_id IS NULL THEN
    RAISE EXCEPTION 'Your cart is empty.' USING ERRCODE = 'P0001';
  END IF;

  PERFORM 1
    FROM public.cart_items ci
   WHERE ci.cart_id = v_cart_id
   ORDER BY ci.id ASC
   FOR UPDATE;

  -- Deterministic lock ordering: products ASC, then inventory ASC (deadlock-free)
  PERFORM 1
    FROM public.products p
   WHERE p.id IN (SELECT product_id FROM public.cart_items WHERE cart_id = v_cart_id)
   ORDER BY p.id ASC
   FOR UPDATE;

  PERFORM 1
    FROM public.inventory inv
   WHERE inv.product_id IN (SELECT product_id FROM public.cart_items WHERE cart_id = v_cart_id)
   ORDER BY inv.product_id ASC
   FOR UPDATE;

  v_plan := public._compute_cart_checkout_plan(v_customer_id, p_delivery_address_id, p_order_type);

  v_order_number := 'PLZ-' || to_char(NOW() AT TIME ZONE 'Asia/Kolkata', 'YYYYMMDD') || '-' || upper(substring(replace(gen_random_uuid()::TEXT, '-', ''), 1, 8));

  INSERT INTO public.orders (
    order_number,
    customer_id,
    delivery_address_id,
    delivery_address_snapshot,
    order_type,
    status,
    currency,
    items_subtotal_inr,
    discount_inr,
    platform_subsidy_inr,
    customer_platform_fee_inr,
    customer_delivery_charge_inr,
    tax_inr,
    grand_total_inr,
    notes,
    placed_at,
    allow_equivalent_replacement,
    replacement_consent_at,
    commission_snapshot_json
  ) VALUES (
    v_order_number,
    v_customer_id,
    (v_plan->>'delivery_address_id')::UUID,
    v_plan->'delivery_address_snapshot',
    'standard'::public.order_type,
    'pending_payment'::public.order_status,
    'INR',
    (v_plan->>'items_subtotal_inr')::NUMERIC,
    0,
    0,
    (v_plan->>'customer_platform_fee_inr')::NUMERIC,
    (v_plan->>'customer_delivery_charge_inr')::NUMERIC,
    (v_plan->>'tax_inr')::NUMERIC,
    (v_plan->>'grand_total_inr')::NUMERIC,
    NULLIF(btrim(COALESCE(p_notes, '')), ''),
    NOW(),
    COALESCE(p_allow_equivalent_replacement, FALSE),
    CASE WHEN COALESCE(p_allow_equivalent_replacement, FALSE) THEN NOW() ELSE NULL END,
    jsonb_build_object(
      'seller_groups', v_plan->'seller_groups',
      'platform_fee_inr', (v_plan->>'customer_platform_fee_inr')::NUMERIC,
      'allocation_basis', 'proportional_line_subtotal',
      'computed_at', NOW()
    )
  ) RETURNING id INTO v_order_id;

  -- Insert order_items with deterministic proportional seller_delivery_share_inr allocation
  FOR v_item IN SELECT * FROM jsonb_array_elements(v_plan->'items')
  LOOP
    v_snapshot_item_ids := array_append(v_snapshot_item_ids, (v_item->>'cart_item_id')::UUID);
    v_seller_key := v_item->>'seller_id';
    v_item_sub := (v_item->>'line_subtotal_inr')::NUMERIC;

    SELECT
      COALESCE((g->>'seller_delivery_share_inr')::NUMERIC, 0),
      COALESCE((g->>'seller_subtotal_inr')::NUMERIC, 0),
      COALESCE((g->>'seller_item_count')::INT, 1)
      INTO v_seller_total_del, v_seller_sub, v_seller_cnt
      FROM jsonb_array_elements(v_plan->'seller_groups') g
     WHERE g->>'seller_id' = v_seller_key
     LIMIT 1;

    v_cur_idx := COALESCE((v_idx_map->>v_seller_key)::INT, 0) + 1;
    v_cur_rem := COALESCE((v_rem_map->>v_seller_key)::NUMERIC, v_seller_total_del);

    IF v_cur_idx >= v_seller_cnt THEN
      -- Final item absorbs rounding residual so sum matches exact paise
      v_del_share := GREATEST(0, round(v_cur_rem, 2));
    ELSIF v_seller_sub > 0 THEN
      v_del_share := round((v_seller_total_del * v_item_sub) / v_seller_sub, 2);
      v_del_share := GREATEST(0, LEAST(v_cur_rem, v_del_share));
    ELSE
      v_del_share := round(v_seller_total_del / v_seller_cnt, 2);
      v_del_share := GREATEST(0, LEAST(v_cur_rem, v_del_share));
    END IF;

    v_idx_map := jsonb_set(v_idx_map, ARRAY[v_seller_key], to_jsonb(v_cur_idx), TRUE);
    v_rem_map := jsonb_set(v_rem_map, ARRAY[v_seller_key], to_jsonb(round(v_cur_rem - v_del_share, 2)), TRUE);

    INSERT INTO public.order_items (
      order_id,
      seller_id,
      product_id,
      batch_id,
      product_name_snapshot,
      unit_price_inr,
      quantity,
      line_subtotal_inr,
      tax_inr,
      commission_inr,
      seller_platform_fee_inr,
      seller_delivery_share_inr,
      fulfilment_status
    ) VALUES (
      v_order_id,
      (v_item->>'seller_id')::UUID,
      (v_item->>'product_id')::UUID,
      NULL,
      v_item->>'product_name',
      (v_item->>'unit_price_inr')::NUMERIC,
      (v_item->>'quantity')::INT,
      v_item_sub,
      (v_item->>'tax_inr')::NUMERIC,
      (v_item->>'commission_inr')::NUMERIC,
      0,
      v_del_share,
      'pending_payment'::public.order_status
    );

    v_audit_items := v_audit_items || jsonb_build_array(
      v_item || jsonb_build_object('seller_delivery_share_inr', v_del_share)
    );

    UPDATE public.inventory
       SET reserved_quantity = reserved_quantity + (v_item->>'quantity')::INT
     WHERE id = (v_item->>'inventory_id')::UUID
       AND (available_quantity - reserved_quantity) >= (v_item->>'quantity')::INT;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Insufficient stock while reserving product "%".', v_item->>'product_name'
        USING ERRCODE = 'P0001';
    END IF;
  END LOOP;

  FOR v_group IN SELECT * FROM jsonb_array_elements(v_plan->'seller_groups')
  LOOP
    INSERT INTO public.order_fulfilment_groups (
      order_id,
      seller_id,
      original_seller_id,
      acceptance_status,
      allow_auto_replacement
    ) VALUES (
      v_order_id,
      (v_group->>'seller_id')::UUID,
      (v_group->>'seller_id')::UUID,
      'pending'::public.acceptance_status,
      COALESCE(p_allow_equivalent_replacement, FALSE)
    );
  END LOOP;

  -- Delete ONLY the exact snapshotted cart_item_ids included in this order
  DELETE FROM public.cart_items
   WHERE cart_id = v_cart_id
     AND id = ANY(v_snapshot_item_ids);

  INSERT INTO public.audit_logs (
    actor_user_id,
    action,
    entity_table,
    entity_id,
    before_state,
    after_state
  ) VALUES (
    v_actor,
    'ORDER_CREATED',
    'orders',
    v_order_id::TEXT,
    jsonb_build_object('cart_id', v_cart_id, 'cart_item_ids', to_jsonb(v_snapshot_item_ids)),
    jsonb_build_object(
      'order_id', v_order_id,
      'order_number', v_order_number,
      'customer_id', v_customer_id,
      'status', 'pending_payment',
      'items_subtotal_inr', (v_plan->>'items_subtotal_inr')::NUMERIC,
      'discount_inr', 0,
      'platform_subsidy_inr', 0,
      'customer_platform_fee_inr', (v_plan->>'customer_platform_fee_inr')::NUMERIC,
      'customer_delivery_charge_inr', (v_plan->>'customer_delivery_charge_inr')::NUMERIC,
      'tax_inr', (v_plan->>'tax_inr')::NUMERIC,
      'grand_total_inr', (v_plan->>'grand_total_inr')::NUMERIC,
      'allocation_basis', 'proportional_line_subtotal',
      'items', v_audit_items
    )
  );

  v_response := jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'order_id', v_order_id,
    'order_number', v_order_number,
    'status', 'pending_payment',
    'currency', 'INR',
    'items_subtotal_inr', (v_plan->>'items_subtotal_inr')::NUMERIC,
    'discount_inr', 0,
    'customer_platform_fee_inr', (v_plan->>'customer_platform_fee_inr')::NUMERIC,
    'customer_delivery_charge_inr', (v_plan->>'customer_delivery_charge_inr')::NUMERIC,
    'tax_inr', (v_plan->>'tax_inr')::NUMERIC,
    'grand_total_inr', (v_plan->>'grand_total_inr')::NUMERIC
  );

  INSERT INTO public.idempotency_keys (key, scope, actor_user_id, response_json, expires_at)
  VALUES (v_clean_key, 'create_order_from_cart', v_actor, v_response, NOW() + INTERVAL '24 hours');

  RETURN v_response;
END;
$$;
REVOKE ALL ON FUNCTION public.create_order_from_cart(UUID, TEXT, public.order_type, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.create_order_from_cart(UUID, TEXT, public.order_type, BOOLEAN, TEXT) TO authenticated;

-- 7. Validate existing financial CHECK constraints on orders / order_items
ALTER TABLE public.orders VALIDATE CONSTRAINT chk_orders_currency_inr;
ALTER TABLE public.orders VALIDATE CONSTRAINT chk_orders_grand_total;
ALTER TABLE public.orders VALIDATE CONSTRAINT chk_orders_no_promo_subsidy;
ALTER TABLE public.order_items VALIDATE CONSTRAINT chk_order_items_line_subtotal;

DO $$
BEGIN
  IF to_regprocedure('public.create_order_from_cart(uuid,text,public.order_type,boolean,text)') IS NULL
     OR to_regprocedure('public.cart_add_item(uuid,integer)') IS NULL
     OR to_regprocedure('public.cart_update_item_qty(uuid,integer)') IS NULL
     OR to_regprocedure('public.cart_remove_item(uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00029]: one or more cart/checkout RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00029]: hardened cart RPCs, lock trigger, proportional delivery allocation, RLS tightening, and constraint validation complete.';
END;
$$;

COMMIT;

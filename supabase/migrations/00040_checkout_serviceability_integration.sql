-- =============================================================================
-- PLAZ Migration 00040: Checkout PIN-Code Serviceability Integration (F11.8)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Integrates public.check_pin_serviceability() inside
-- public._compute_cart_checkout_plan() so BOTH preview_cart_checkout() AND
-- atomic create_order_from_cart() independently validate every seller
-- fulfilment group before allowing checkout or reserving inventory.
--
-- Zero changes to pricing formulas, seller/customer shares, advisory locks,
-- idempotency, inventory locking, or migrations 00001–00039.
-- =============================================================================

BEGIN;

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
  v_svc             JSONB;
  v_svc_reason      TEXT;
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

  -- Multi-seller delivery calculation + F11.8 PIN serviceability enforcement per seller group
  FOR v_srec IN
    SELECT
      p.seller_id,
      s.city AS seller_city,
      s.state AS seller_state,
      s.postal_code AS seller_postal_code,
      round(SUM(p.net_weight_kg * ci.quantity), 3) AS total_weight_kg,
      round(SUM(p.base_price_inr * ci.quantity), 2) AS seller_subtotal_inr,
      COUNT(*)::INT AS seller_item_count,
      bool_or(p.requires_cold_chain) AS requires_cold_chain
    FROM public.cart_items ci
    JOIN public.products p ON p.id = ci.product_id
    JOIN public.sellers s ON s.id = p.seller_id
    WHERE ci.cart_id = v_cart_id
    GROUP BY p.seller_id, s.city, s.state, s.postal_code
    ORDER BY p.seller_id ASC
  LOOP
    -- Validate seller pickup & customer delivery PIN serviceability independently per group
    v_svc := public.check_pin_serviceability(
      v_srec.seller_postal_code,
      v_addr.postal_code,
      v_srec.requires_cold_chain
    );
    IF COALESCE((v_svc->>'serviceable')::BOOLEAN, FALSE) IS NOT TRUE THEN
      v_svc_reason := COALESCE(v_svc->>'reason', 'route_not_serviceable');
      RAISE EXCEPTION 'Delivery serviceability check failed: %', v_svc_reason
        USING ERRCODE = 'P0001';
    END IF;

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
        'seller_delivery_share_inr', v_seller_share,
        'serviceable', TRUE,
        'origin_hub_id', v_svc->'selected_origin_hub'->>'hub_id',
        'origin_hub_code', v_svc->'selected_origin_hub'->>'code',
        'destination_hub_id', v_svc->'selected_destination_hub'->>'hub_id',
        'destination_hub_code', v_svc->'selected_destination_hub'->>'code'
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

DO $$
BEGIN
  RAISE NOTICE 'PASS [00040]: checkout serviceability enforcement integrated into _compute_cart_checkout_plan().';
END;
$$;

COMMIT;

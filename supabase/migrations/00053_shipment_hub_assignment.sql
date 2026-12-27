-- =============================================================================
-- PLAZ Migration 00053: Automatic Origin & Destination Hub Assignment (F12.44)
-- LOCAL PROPOSAL ONLY — NOT applied to Staging or Production.
--
-- Updates public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) to populate
-- logistics_shipments.origin_hub_id and destination_hub_id using active
-- mappings in public.hub_serviceable_postal_codes joined to active
-- public.collection_hubs.
--
-- Safety invariants:
--   - Zero hardcoded hub IDs.
--   - Ambiguous (>1 active hub for a PIN) or unmapped (0 hubs) PINs safely
--     leave the corresponding hub_id NULL and emit a structured reason in
--     audit_logs and the RPC JSON response.
--   - Exact function signature, SECURITY DEFINER, search_path, and grants
--     preserved from migration 00032.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.seller_mark_shipment_ready(
  p_order_id         UUID,
  p_actual_weight_kg NUMERIC DEFAULT NULL,
  p_note             TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor             UUID := (SELECT auth.uid());
  v_seller_id         UUID;
  v_ord               public.orders%ROWTYPE;
  v_fg                public.order_fulfilment_groups%ROWTYPE;
  v_ship              public.logistics_shipments%ROWTYPE;
  v_weight            NUMERIC(10, 3);
  v_scope             public.delivery_scope;
  v_s_city            TEXT;
  v_s_state           TEXT;
  v_s_postal          TEXT;
  v_c_postal          TEXT;
  v_origin_count      INTEGER := 0;
  v_dest_count        INTEGER := 0;
  v_origin_hub_id     UUID := NULL;
  v_dest_hub_id       UUID := NULL;
  v_origin_reason     TEXT := 'missing_postal_code';
  v_dest_reason       TEXT := 'missing_postal_code';
  v_hub_assign_status TEXT;
  v_track             TEXT;
  v_cust_uid          UUID;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_seller_id := public.current_seller_id();
  IF v_seller_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated seller profile not found.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_fg
    FROM public.order_fulfilment_groups
   WHERE order_id = p_order_id AND seller_id = v_seller_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Access denied: seller does not have a fulfilment group for this order.' USING ERRCODE = '42501';
  END IF;
  IF v_fg.acceptance_status NOT IN ('accepted'::public.acceptance_status, 'partially_accepted'::public.acceptance_status) THEN
    RAISE EXCEPTION 'Seller must accept the fulfilment group before marking shipment ready (current: %).', v_fg.acceptance_status
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ship
    FROM public.logistics_shipments
   WHERE order_id = p_order_id AND seller_id = v_seller_id
   FOR UPDATE;

  IF FOUND THEN
    v_hub_assign_status := CASE
      WHEN v_ship.origin_hub_id IS NOT NULL AND v_ship.destination_hub_id IS NOT NULL THEN 'assigned'
      WHEN v_ship.origin_hub_id IS NOT NULL THEN 'origin_only'
      WHEN v_ship.destination_hub_id IS NOT NULL THEN 'destination_only'
      ELSE 'unassigned'
    END;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'shipment_id', v_ship.id,
      'tracking_number', v_ship.tracking_number,
      'status', v_ship.status,
      'origin_hub_id', v_ship.origin_hub_id,
      'destination_hub_id', v_ship.destination_hub_id,
      'hub_assignment_status', v_hub_assign_status
    );
  END IF;

  SELECT city, state, postal_code
    INTO v_s_city, v_s_state, v_s_postal
    FROM public.sellers
   WHERE id = v_seller_id;

  v_c_postal := NULLIF(btrim(COALESCE(v_ord.delivery_address_snapshot->>'postal_code', '')), '');
  v_s_postal := NULLIF(btrim(COALESCE(v_s_postal, '')), '');

  IF lower(btrim(COALESCE(v_s_state, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'state', ''))) THEN
    v_scope := 'interstate'::public.delivery_scope;
  ELSIF lower(btrim(COALESCE(v_s_city, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'city', ''))) THEN
    v_scope := 'same_state'::public.delivery_scope;
  ELSE
    v_scope := 'same_city'::public.delivery_scope;
  END IF;

  -- Resolve origin hub strictly from active hub_serviceable_postal_codes + active collection_hubs
  IF v_s_postal IS NOT NULL AND v_s_postal ~ '^[0-9]{6}$' THEN
    SELECT COUNT(*)::INTEGER, (ARRAY_AGG(ch.id ORDER BY ch.code ASC))[1]
      INTO v_origin_count, v_origin_hub_id
      FROM public.hub_serviceable_postal_codes hsp
      JOIN public.collection_hubs ch ON ch.id = hsp.hub_id
     WHERE hsp.postal_code = v_s_postal
       AND hsp.is_active = TRUE
       AND ch.is_active = TRUE;

    IF v_origin_count = 1 THEN
      v_origin_reason := 'assigned';
    ELSIF v_origin_count = 0 THEN
      v_origin_hub_id := NULL;
      v_origin_reason := 'unmapped';
    ELSE
      v_origin_hub_id := NULL;
      v_origin_reason := 'ambiguous';
    END IF;
  END IF;

  -- Resolve destination hub strictly from active hub_serviceable_postal_codes + active collection_hubs
  IF v_c_postal IS NOT NULL AND v_c_postal ~ '^[0-9]{6}$' THEN
    SELECT COUNT(*)::INTEGER, (ARRAY_AGG(ch.id ORDER BY ch.code ASC))[1]
      INTO v_dest_count, v_dest_hub_id
      FROM public.hub_serviceable_postal_codes hsp
      JOIN public.collection_hubs ch ON ch.id = hsp.hub_id
     WHERE hsp.postal_code = v_c_postal
       AND hsp.is_active = TRUE
       AND ch.is_active = TRUE;

    IF v_dest_count = 1 THEN
      v_dest_reason := 'assigned';
    ELSIF v_dest_count = 0 THEN
      v_dest_hub_id := NULL;
      v_dest_reason := 'unmapped';
    ELSE
      v_dest_hub_id := NULL;
      v_dest_reason := 'ambiguous';
    END IF;
  END IF;

  v_hub_assign_status := CASE
    WHEN v_origin_hub_id IS NOT NULL AND v_dest_hub_id IS NOT NULL THEN 'assigned'
    WHEN v_origin_hub_id IS NOT NULL THEN 'origin_only'
    WHEN v_dest_hub_id IS NOT NULL THEN 'destination_only'
    ELSE 'unassigned'
  END;

  IF p_actual_weight_kg IS NOT NULL AND p_actual_weight_kg > 0 THEN
    v_weight := round(p_actual_weight_kg, 3);
  ELSE
    SELECT COALESCE(round(SUM(p.net_weight_kg * COALESCE(oi.accepted_quantity, oi.quantity)), 3), 0.1)
      INTO v_weight
      FROM public.order_items oi
      JOIN public.products p ON p.id = oi.product_id
     WHERE oi.order_id = p_order_id AND oi.seller_id = v_seller_id
       AND oi.fulfilment_status <> 'cancelled'::public.order_status;
  END IF;

  v_track := 'TRK-' || to_char(NOW() AT TIME ZONE 'Asia/Kolkata', 'YYYYMMDD') || '-' || upper(substring(replace(gen_random_uuid()::TEXT, '-', ''), 1, 8));

  INSERT INTO public.logistics_shipments (
    tracking_number, order_id, seller_id, origin_hub_id, destination_hub_id, scope, status,
    actual_weight_kg, volumetric_weight_kg, chargeable_weight_kg, distance_km, seller_dropped_at
  ) VALUES (
    v_track, p_order_id, v_seller_id, v_origin_hub_id, v_dest_hub_id, v_scope, 'awaiting_seller_dropoff'::public.shipment_status,
    GREATEST(0.001, v_weight), 0, GREATEST(0.001, v_weight), 0, NOW()
  ) RETURNING * INTO v_ship;

  INSERT INTO public.shipment_custody_events (
    shipment_id, actor_user_id, actor_role, from_status, to_status, hub_id, note
  ) VALUES (
    v_ship.id, v_actor, 'seller', NULL, 'awaiting_seller_dropoff'::public.shipment_status,
    v_origin_hub_id, NULLIF(btrim(COALESCE(p_note, '')), '')
  );

  SELECT user_id INTO v_cust_uid FROM public.customers WHERE id = v_ord.customer_id;
  IF v_cust_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_uid, 'in_app', 'Shipment packed & ready',
      format('Shipment %s for order %s is packed and awaiting pickup.', v_track, v_ord.order_number),
      jsonb_build_object(
        'order_id', p_order_id,
        'shipment_id', v_ship.id,
        'tracking_number', v_track,
        'hub_assignment_status', v_hub_assign_status
      )
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'SHIPMENT_READY_FOR_PICKUP', 'logistics_shipments', v_ship.id::TEXT,
    jsonb_build_object(
      'order_id', p_order_id,
      'tracking_number', v_track,
      'status', v_ship.status,
      'weight_kg', v_weight,
      'origin_hub_id', v_origin_hub_id,
      'destination_hub_id', v_dest_hub_id,
      'origin_hub_reason', v_origin_reason,
      'destination_hub_reason', v_dest_reason,
      'hub_assignment_status', v_hub_assign_status
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'shipment_id', v_ship.id,
    'tracking_number', v_track,
    'status', v_ship.status,
    'origin_hub_id', v_origin_hub_id,
    'destination_hub_id', v_dest_hub_id,
    'origin_hub_reason', v_origin_reason,
    'destination_hub_reason', v_dest_reason,
    'hub_assignment_status', v_hub_assign_status
  );
END;
$$;

REVOKE ALL ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) TO authenticated;

COMMIT;

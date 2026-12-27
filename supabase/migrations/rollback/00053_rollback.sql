-- =============================================================================
-- PLAZ Migration 00053 Rollback: Restore 00032 seller_mark_shipment_ready()
-- LOCAL PROPOSAL ONLY — NOT applied to Staging or Production.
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
  v_actor      UUID := (SELECT auth.uid());
  v_seller_id  UUID;
  v_ord        public.orders%ROWTYPE;
  v_fg         public.order_fulfilment_groups%ROWTYPE;
  v_ship       public.logistics_shipments%ROWTYPE;
  v_weight     NUMERIC(10, 3);
  v_scope      public.delivery_scope;
  v_s_city     TEXT;
  v_s_state    TEXT;
  v_track      TEXT;
  v_cust_uid   UUID;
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
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'shipment_id', v_ship.id,
      'tracking_number', v_ship.tracking_number,
      'status', v_ship.status
    );
  END IF;

  SELECT city, state INTO v_s_city, v_s_state FROM public.sellers WHERE id = v_seller_id;
  IF lower(btrim(COALESCE(v_s_state, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'state', ''))) THEN
    v_scope := 'interstate'::public.delivery_scope;
  ELSIF lower(btrim(COALESCE(v_s_city, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'city', ''))) THEN
    v_scope := 'same_state'::public.delivery_scope;
  ELSE
    v_scope := 'same_city'::public.delivery_scope;
  END IF;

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
    tracking_number, order_id, seller_id, scope, status,
    actual_weight_kg, volumetric_weight_kg, chargeable_weight_kg, distance_km, seller_dropped_at
  ) VALUES (
    v_track, p_order_id, v_seller_id, v_scope, 'awaiting_seller_dropoff'::public.shipment_status,
    GREATEST(0.001, v_weight), 0, GREATEST(0.001, v_weight), 0, NOW()
  ) RETURNING * INTO v_ship;

  INSERT INTO public.shipment_custody_events (
    shipment_id, actor_user_id, actor_role, from_status, to_status, note
  ) VALUES (
    v_ship.id, v_actor, 'seller', NULL, 'awaiting_seller_dropoff'::public.shipment_status, NULLIF(btrim(COALESCE(p_note, '')), '')
  );

  SELECT user_id INTO v_cust_uid FROM public.customers WHERE id = v_ord.customer_id;
  IF v_cust_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_uid, 'in_app', 'Shipment packed & ready',
      format('Shipment %s for order %s is packed and awaiting pickup.', v_track, v_ord.order_number),
      jsonb_build_object('order_id', p_order_id, 'shipment_id', v_ship.id, 'tracking_number', v_track)
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'SHIPMENT_READY_FOR_PICKUP', 'logistics_shipments', v_ship.id::TEXT,
    jsonb_build_object('order_id', p_order_id, 'tracking_number', v_track, 'status', v_ship.status, 'weight_kg', v_weight)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'shipment_id', v_ship.id,
    'tracking_number', v_track,
    'status', v_ship.status
  );
END;
$$;

REVOKE ALL ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) TO authenticated;

COMMIT;

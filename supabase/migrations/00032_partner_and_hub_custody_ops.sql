-- =============================================================================
-- PLAZ Migration 00032: Partner & Hub Physical Custody Lifecycle
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Reuses existing public.logistics_shipments, public.delivery_assignments,
-- public.collection_hubs, public.delivery_partners, public.notifications,
-- and public.audit_logs. Adds immutable public.shipment_custody_events ledger
-- and 3 atomic SECURITY DEFINER RPCs.
-- Zero payment, refund, wallet, payout, or settlement side effects.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.shipment_custody_events (
  id                UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id       UUID NOT NULL REFERENCES public.logistics_shipments(id) ON DELETE RESTRICT,
  assignment_id     UUID NULL REFERENCES public.delivery_assignments(id) ON DELETE SET NULL,
  hub_id            UUID NULL REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  actor_user_id     UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  actor_role        TEXT NOT NULL,
  from_status       public.shipment_status NULL,
  to_status         public.shipment_status NOT NULL,
  quantity_expected INTEGER NULL CHECK (quantity_expected IS NULL OR quantity_expected >= 0),
  quantity_observed INTEGER NULL CHECK (quantity_observed IS NULL OR quantity_observed >= 0),
  note              TEXT NULL,
  created_at        TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.shipment_custody_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.shipment_custody_events FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.shipment_custody_events TO authenticated;

DROP POLICY IF EXISTS custody_events_read ON public.shipment_custody_events;
CREATE POLICY custody_events_read ON public.shipment_custody_events
  FOR SELECT
  TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.logistics_shipments ls
       WHERE ls.id = shipment_custody_events.shipment_id
         AND (
           ls.seller_id = public.current_seller_id()
           OR public.customer_owns_order(ls.order_id)
           OR public.partner_assigned_to_shipment(ls.id)
           OR public.is_ops_admin()
           OR public.is_hub_manager_for(ls.origin_hub_id)
           OR public.is_hub_manager_for(ls.destination_hub_id)
           OR public.has_role('support_agent'::public.plaz_role)
         )
    )
  );

-- 1. Seller marks accepted order ready for pickup / hub dropoff (idempotent)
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

-- 2. Admin / Hub Manager assigns or reassigns a delivery partner
CREATE OR REPLACE FUNCTION public.admin_assign_delivery_partner(
  p_shipment_id     UUID,
  p_partner_id      UUID,
  p_assignment_type public.delivery_assignment_type,
  p_hub_id          UUID DEFAULT NULL,
  p_notes           TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_ship       public.logistics_shipments%ROWTYPE;
  v_partner    public.delivery_partners%ROWTYPE;
  v_assign_id  UUID;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_ops_admin() OR (p_hub_id IS NOT NULL AND public.is_hub_manager_for(p_hub_id))) THEN
    RAISE EXCEPTION 'Only authorised ops admins or hub managers may assign delivery partners.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ship FROM public.logistics_shipments WHERE id = p_shipment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_partner FROM public.delivery_partners WHERE id = p_partner_id;
  IF NOT FOUND OR v_partner.status <> 'active'::public.account_status THEN
    RAISE EXCEPTION 'Delivery partner not found or not active.' USING ERRCODE = 'P0001';
  END IF;

  -- Cancel prior active assignment of same type when reassigning
  UPDATE public.delivery_assignments
     SET status = 'cancelled',
         notes = COALESCE(NULLIF(btrim(COALESCE(p_notes, '')), ''), 'Reassigned by operations')
   WHERE shipment_id = p_shipment_id
     AND assignment_type = p_assignment_type
     AND status IN ('assigned', 'accepted', 'picked_up', 'in_transit');

  INSERT INTO public.delivery_assignments (
    shipment_id, delivery_partner_id, assignment_type, hub_id, status, assigned_by, notes
  ) VALUES (
    p_shipment_id, p_partner_id, p_assignment_type, p_hub_id, 'assigned', v_actor, NULLIF(btrim(COALESCE(p_notes, '')), '')
  ) RETURNING id INTO v_assign_id;

  INSERT INTO public.notifications (user_id, channel, title, body, data_json)
  VALUES (
    v_partner.user_id, 'in_app', 'New delivery assignment',
    format('Assigned %s task for shipment %s.', p_assignment_type, v_ship.tracking_number),
    jsonb_build_object('shipment_id', p_shipment_id, 'assignment_id', v_assign_id, 'assignment_type', p_assignment_type)
  );

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'DELIVERY_PARTNER_ASSIGNED', 'delivery_assignments', v_assign_id::TEXT,
    jsonb_build_object('shipment_id', p_shipment_id, 'delivery_partner_id', p_partner_id, 'assignment_type', p_assignment_type, 'hub_id', p_hub_id)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'assignment_id', v_assign_id,
    'shipment_id', p_shipment_id,
    'delivery_partner_id', p_partner_id,
    'assignment_type', p_assignment_type
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_assign_delivery_partner(UUID, UUID, public.delivery_assignment_type, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_assign_delivery_partner(UUID, UUID, public.delivery_assignment_type, UUID, TEXT) TO authenticated;

-- 3. Authoritative shipment custody state-machine transition RPC
CREATE OR REPLACE FUNCTION public.advance_shipment_status(
  p_shipment_id       UUID,
  p_next_status       public.shipment_status,
  p_quantity_expected INTEGER DEFAULT NULL,
  p_quantity_observed INTEGER DEFAULT NULL,
  p_note              TEXT DEFAULT NULL,
  p_hub_id            UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_ship       public.logistics_shipments%ROWTYPE;
  v_assign_id  UUID;
  v_assign_otp BOOLEAN := FALSE;
  v_is_admin   BOOLEAN := public.is_ops_admin();
  v_is_hub     BOOLEAN := (p_hub_id IS NOT NULL AND public.is_hub_manager_for(p_hub_id));
  v_is_partner BOOLEAN := FALSE;
  v_actor_role TEXT;
  v_note       TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_cust_uid   UUID;
  v_allowed    BOOLEAN := FALSE;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ship FROM public.logistics_shipments WHERE id = p_shipment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment not found.' USING ERRCODE = 'P0002';
  END IF;

  v_is_partner := EXISTS (
    SELECT 1
      FROM public.delivery_assignments da
     WHERE da.shipment_id = p_shipment_id
       AND da.delivery_partner_id = public.current_delivery_partner_id()
       AND da.status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
  );
  IF NOT (v_is_admin OR v_is_hub OR v_is_partner) THEN
    RAISE EXCEPTION 'Access denied: not authorised for this shipment.' USING ERRCODE = '42501';
  END IF;

  v_actor_role := CASE
    WHEN v_is_admin THEN 'ops_admin'
    WHEN v_is_hub THEN 'hub_manager'
    ELSE 'delivery_partner'
  END;

  IF v_ship.status = p_next_status THEN
    RAISE EXCEPTION 'Shipment is already in status %.', p_next_status USING ERRCODE = '22023';
  END IF;

  -- Valid state transitions (exception/returned permitted from any non-terminal state with note)
  v_allowed := (
    (v_ship.status = 'awaiting_seller_dropoff' AND p_next_status = 'received_at_origin_hub')
    OR (v_ship.status = 'received_at_origin_hub' AND p_next_status = 'inspected')
    OR (v_ship.status = 'inspected' AND p_next_status IN ('consolidated', 'in_transit', 'out_for_delivery'))
    OR (v_ship.status = 'consolidated' AND p_next_status = 'in_transit')
    OR (v_ship.status = 'in_transit' AND p_next_status IN ('received_at_destination_hub', 'out_for_delivery'))
    OR (v_ship.status = 'received_at_destination_hub' AND p_next_status = 'out_for_delivery')
    OR (v_ship.status = 'out_for_delivery' AND p_next_status = 'delivered')
    OR (v_ship.status NOT IN ('delivered', 'returned') AND p_next_status IN ('exception', 'returned'))
  );

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Invalid shipment transition: % -> %.', v_ship.status, p_next_status USING ERRCODE = '22023';
  END IF;

  IF p_next_status IN ('exception', 'returned') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Reason (min 5 characters) is mandatory for %.', p_next_status USING ERRCODE = '22023';
  END IF;

  IF p_quantity_expected IS NOT NULL AND p_quantity_observed IS NOT NULL
     AND p_quantity_expected <> p_quantity_observed
     AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Discrepancy note (min 5 characters) is mandatory when observed quantity differs from expected.'
      USING ERRCODE = '22023';
  END IF;

  SELECT id, delivery_otp_verified
    INTO v_assign_id, v_assign_otp
    FROM public.delivery_assignments
   WHERE shipment_id = p_shipment_id
     AND status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
   ORDER BY created_at DESC
   LIMIT 1;

  -- Preserve 00018 OTP security invariant: delivery partners cannot mark delivered without server-verified OTP.
  IF p_next_status = 'delivered' AND v_assign_id IS NOT NULL THEN
    IF v_actor_role = 'delivery_partner' AND NOT COALESCE(v_assign_otp, FALSE) THEN
      RAISE EXCEPTION 'Delivery OTP must be server-verified before marking shipment delivered.'
        USING ERRCODE = '22023';
    END IF;
    IF v_actor_role IN ('ops_admin', 'hub_manager') AND NOT COALESCE(v_assign_otp, FALSE) AND length(COALESCE(v_note, '')) < 5 THEN
      RAISE EXCEPTION 'Admin/hub delivery override without OTP requires a reason (min 5 characters).'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  UPDATE public.logistics_shipments
     SET status                  = p_next_status,
         origin_hub_id           = CASE WHEN p_next_status = 'received_at_origin_hub' THEN COALESCE(p_hub_id, origin_hub_id) ELSE origin_hub_id END,
         destination_hub_id      = CASE WHEN p_next_status = 'received_at_destination_hub' THEN COALESCE(p_hub_id, destination_hub_id) ELSE destination_hub_id END,
         origin_received_at      = CASE WHEN p_next_status = 'received_at_origin_hub' THEN NOW() ELSE origin_received_at END,
         destination_received_at = CASE WHEN p_next_status = 'received_at_destination_hub' THEN NOW() ELSE destination_received_at END,
         delivered_at            = CASE WHEN p_next_status = 'delivered' THEN NOW() ELSE delivered_at END
   WHERE id = p_shipment_id;

  IF p_next_status = 'delivered' AND v_assign_id IS NOT NULL THEN
    UPDATE public.delivery_assignments
       SET status = 'completed',
           completed_at = NOW()
     WHERE id = v_assign_id;
  END IF;

  -- Sync order_items fulfilment_status for non-cancelled items of this seller
  IF p_next_status IN ('received_at_origin_hub', 'inspected', 'in_transit', 'received_at_destination_hub', 'out_for_delivery', 'delivered') THEN
    UPDATE public.order_items
       SET fulfilment_status = CASE p_next_status
             WHEN 'received_at_origin_hub' THEN 'hub_received'::public.order_status
             WHEN 'inspected' THEN 'quality_checked'::public.order_status
             WHEN 'in_transit' THEN 'in_transit'::public.order_status
             WHEN 'received_at_destination_hub' THEN 'at_destination_hub'::public.order_status
             WHEN 'out_for_delivery' THEN 'out_for_delivery'::public.order_status
             ELSE 'delivered'::public.order_status
           END,
           delivered_at = CASE WHEN p_next_status = 'delivered' THEN NOW() ELSE delivered_at END
     WHERE order_id = v_ship.order_id
       AND seller_id = v_ship.seller_id
       AND fulfilment_status <> 'cancelled'::public.order_status;
  END IF;

  -- Sync parent order delivered_at when all non-cancelled items are delivered
  IF p_next_status = 'delivered' AND NOT EXISTS (
    SELECT 1 FROM public.order_items
     WHERE order_id = v_ship.order_id
       AND fulfilment_status NOT IN ('delivered'::public.order_status, 'cancelled'::public.order_status)
  ) THEN
    UPDATE public.orders
       SET status = 'delivered'::public.order_status,
           delivered_at = NOW()
     WHERE id = v_ship.order_id;
  END IF;

  INSERT INTO public.shipment_custody_events (
    shipment_id, assignment_id, hub_id, actor_user_id, actor_role,
    from_status, to_status, quantity_expected, quantity_observed, note
  ) VALUES (
    p_shipment_id, v_assign_id, p_hub_id, v_actor, v_actor_role,
    v_ship.status, p_next_status, p_quantity_expected, p_quantity_observed, v_note
  );

  SELECT c.user_id INTO v_cust_uid
    FROM public.orders o
    JOIN public.customers c ON c.id = o.customer_id
   WHERE o.id = v_ship.order_id;

  IF v_cust_uid IS NOT NULL AND p_next_status IN ('in_transit', 'out_for_delivery', 'delivered', 'exception', 'returned') THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_uid, 'in_app',
      format('Shipment %s', replace(p_next_status::TEXT, '_', ' ')),
      format('Shipment %s moved to %s.%s', v_ship.tracking_number, p_next_status, CASE WHEN v_note IS NOT NULL THEN ' Note: ' || v_note ELSE '' END),
      jsonb_build_object('order_id', v_ship.order_id, 'shipment_id', p_shipment_id, 'status', p_next_status)
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'SHIPMENT_STATUS_ADVANCED', 'logistics_shipments', p_shipment_id::TEXT,
    jsonb_build_object('status', v_ship.status),
    jsonb_build_object(
      'status', p_next_status,
      'actor_role', v_actor_role,
      'hub_id', p_hub_id,
      'quantity_expected', p_quantity_expected,
      'quantity_observed', p_quantity_observed,
      'note', v_note
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'shipment_id', p_shipment_id,
    'from_status', v_ship.status,
    'to_status', p_next_status,
    'actor_role', v_actor_role
  );
END;
$$;
REVOKE ALL ON FUNCTION public.advance_shipment_status(UUID, public.shipment_status, INTEGER, INTEGER, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.advance_shipment_status(UUID, public.shipment_status, INTEGER, INTEGER, TEXT, UUID) TO authenticated;

DO $$
BEGIN
  IF to_regclass('public.shipment_custody_events') IS NULL
     OR to_regprocedure('public.seller_mark_shipment_ready(uuid,numeric,text)') IS NULL
     OR to_regprocedure('public.admin_assign_delivery_partner(uuid,uuid,public.delivery_assignment_type,uuid,text)') IS NULL
     OR to_regprocedure('public.advance_shipment_status(uuid,public.shipment_status,integer,integer,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00032]: one or more logistics custody objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00032]: shipment_custody_events ledger and 3 custody transition RPCs created.';
END;
$$;

COMMIT;

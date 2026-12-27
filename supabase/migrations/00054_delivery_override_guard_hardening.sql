-- =============================================================================
-- PLAZ Migration 00054: Delivery Completion OTP/POD & Override Guard Hardening
-- Phase: F12.46A — LOCAL PROPOSAL ONLY (NOT applied to Staging or Production)
--
-- Resolves F12.45 findings:
--   - F45-P2-01: Unconditionally validates p_next_status = 'delivered' even when
--                v_assign_id IS NULL (requires min 10-char admin reason and logs
--                delivery_override_no_assignment = true in audit_logs).
--   - F45-P2-02: Aligns advance_shipment_status() with chk_assignment_completed_otp
--                (00033): active delivery assignments CANNOT be completed without
--                server-verified OTP or verified POD (pod_verified AND pod_record_id).
--                The existing CHECK constraint is NOT weakened.
-- =============================================================================

BEGIN;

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
  v_actor        UUID := (SELECT auth.uid());
  v_ship         public.logistics_shipments%ROWTYPE;
  v_assign_id    UUID;
  v_assign_otp   BOOLEAN := FALSE;
  v_assign_pod   BOOLEAN := FALSE;
  v_override     BOOLEAN := FALSE;
  v_is_admin     BOOLEAN := public.is_ops_admin();
  v_is_hub       BOOLEAN := (p_hub_id IS NOT NULL AND public.is_hub_manager_for(p_hub_id));
  v_is_partner   BOOLEAN := FALSE;
  v_actor_role   TEXT;
  v_note         TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_cust_uid     UUID;
  v_allowed      BOOLEAN := FALSE;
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

  SELECT id,
         COALESCE(delivery_otp_verified, FALSE),
         (COALESCE(pod_verified, FALSE) AND pod_record_id IS NOT NULL)
    INTO v_assign_id, v_assign_otp, v_assign_pod
    FROM public.delivery_assignments
   WHERE shipment_id = p_shipment_id
     AND status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
   ORDER BY created_at DESC
   LIMIT 1;

  -- F45-P2-01 & F45-P2-02: Unconditional delivery completion verification.
  -- Preserves chk_assignment_completed_otp (00033) without weakening.
  IF p_next_status = 'delivered' THEN
    IF v_assign_id IS NOT NULL THEN
      IF NOT (COALESCE(v_assign_otp, FALSE) OR COALESCE(v_assign_pod, FALSE)) THEN
        RAISE EXCEPTION 'Active delivery assignment cannot be completed without server-verified OTP or verified POD.'
          USING ERRCODE = '22023';
      END IF;
    ELSE
      IF v_actor_role NOT IN ('ops_admin', 'hub_manager') THEN
        RAISE EXCEPTION 'Delivery without an active verified assignment is forbidden for role %.', v_actor_role
          USING ERRCODE = '42501';
      END IF;
      IF length(COALESCE(v_note, '')) < 10 THEN
        RAISE EXCEPTION 'Admin/hub delivery completion without an active assignment requires an audit reason (min 10 characters).'
          USING ERRCODE = '22023';
      END IF;
      v_override := TRUE;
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
      'note', v_note,
      'delivery_override_no_assignment', v_override
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'shipment_id', p_shipment_id,
    'from_status', v_ship.status,
    'to_status', p_next_status,
    'actor_role', v_actor_role,
    'delivery_override_no_assignment', v_override
  );
END;
$$;

REVOKE ALL ON FUNCTION public.advance_shipment_status(UUID, public.shipment_status, INTEGER, INTEGER, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.advance_shipment_status(UUID, public.shipment_status, INTEGER, INTEGER, TEXT, UUID) TO authenticated;

COMMIT;

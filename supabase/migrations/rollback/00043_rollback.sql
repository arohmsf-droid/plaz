-- =============================================================================
-- PLAZ Rollback 00043: Restore pre-00043 partner helpers and assignment RPC
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.review_delivery_partner(UUID, TEXT, TEXT, UUID);
DROP FUNCTION IF EXISTS public.partner_set_availability(BOOLEAN);

CREATE OR REPLACE FUNCTION public.current_delivery_partner_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT dp.id FROM public.delivery_partners dp WHERE dp.user_id = auth.uid() LIMIT 1;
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
  IF NOT FOUND THEN RAISE EXCEPTION 'Shipment not found.' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO v_partner FROM public.delivery_partners WHERE id = p_partner_id;
  IF NOT FOUND OR v_partner.status <> 'active'::public.account_status THEN
    RAISE EXCEPTION 'Delivery partner not found or not active.' USING ERRCODE = 'P0001';
  END IF;
  UPDATE public.delivery_assignments
     SET status = 'cancelled',
         notes = COALESCE(NULLIF(btrim(COALESCE(p_notes, '')), ''), 'Reassigned by operations')
   WHERE shipment_id = p_shipment_id AND assignment_type = p_assignment_type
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
    'ok', TRUE, 'assignment_id', v_assign_id, 'shipment_id', p_shipment_id,
    'delivery_partner_id', p_partner_id, 'assignment_type', p_assignment_type
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_assign_delivery_partner(UUID, UUID, public.delivery_assignment_type, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_assign_delivery_partner(UUID, UUID, public.delivery_assignment_type, UUID, TEXT) TO authenticated;

ALTER TABLE public.delivery_partners
  DROP COLUMN IF EXISTS partner_type,
  DROP COLUMN IF EXISTS business_name,
  DROP COLUMN IF EXISTS driving_licence_masked,
  DROP COLUMN IF EXISTS emergency_contact,
  DROP COLUMN IF EXISTS operating_postal_codes,
  DROP COLUMN IF EXISTS capacity_kg,
  DROP COLUMN IF EXISTS review_note,
  DROP COLUMN IF EXISTS approved_by,
  DROP COLUMN IF EXISTS approved_at;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00043_rollback]: pre-00043 partner helpers and assignment RPC restored.';
END;
$$;

COMMIT;

-- =============================================================================
-- PLAZ Migration 00043: Delivery Partner Security, Availability & Review (F12.4)
-- Local implementation ONLY — NOT applied to Staging or Production.
--
-- Remediates F12.1 findings:
--   1. current_delivery_partner_id() now requires status = 'active' so
--      suspended/pending/rejected partners immediately lose RLS access.
--   2. partner_assigned_to_shipment() now excludes cancelled assignments.
--   3. admin_assign_delivery_partner() now requires is_available = TRUE in
--      addition to status = 'active'.
--   4. advance_shipment_status() and submit_delivery_pod() revalidate partner
--      status = 'active' on every operational execution.
--   5. Adds partner_set_availability(BOOLEAN) and atomic
--      review_delivery_partner() RPCs with audit_logs + in-app notifications.
--   6. Adds nullable onboarding fields on public.delivery_partners.
-- Zero changes to migrations 00001–00042.
-- =============================================================================

BEGIN;

-- 1. Additive onboarding fields on public.delivery_partners (nullable)
ALTER TABLE public.delivery_partners
  ADD COLUMN IF NOT EXISTS partner_type TEXT
    CHECK (partner_type IS NULL OR partner_type IN ('individual', 'fleet_operator', 'logistics_company')),
  ADD COLUMN IF NOT EXISTS business_name TEXT,
  ADD COLUMN IF NOT EXISTS driving_licence_masked TEXT,
  ADD COLUMN IF NOT EXISTS emergency_contact TEXT,
  ADD COLUMN IF NOT EXISTS operating_postal_codes TEXT[],
  ADD COLUMN IF NOT EXISTS capacity_kg NUMERIC(10, 2) CHECK (capacity_kg IS NULL OR capacity_kg > 0),
  ADD COLUMN IF NOT EXISTS review_note TEXT,
  ADD COLUMN IF NOT EXISTS approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS approved_at TIMESTAMPTZ;

-- 2. Harden current_delivery_partner_id(): active partners only
CREATE OR REPLACE FUNCTION public.current_delivery_partner_id()
RETURNS UUID
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT dp.id
    FROM public.delivery_partners dp
   WHERE dp.user_id = (SELECT auth.uid())
     AND dp.status = 'active'::public.account_status
   LIMIT 1;
$$;

-- 3. Harden partner_assigned_to_shipment(): exclude cancelled assignments
CREATE OR REPLACE FUNCTION public.partner_assigned_to_shipment(target_shipment_id UUID)
RETURNS BOOLEAN
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.delivery_assignments da
     WHERE da.shipment_id = target_shipment_id
       AND da.delivery_partner_id = public.current_delivery_partner_id()
       AND da.status <> 'cancelled'
  );
$$;

-- 4. Secure partner availability toggle RPC
CREATE OR REPLACE FUNCTION public.partner_set_availability(p_is_available BOOLEAN)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor UUID := (SELECT auth.uid());
  v_dp    public.delivery_partners%ROWTYPE;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_dp
    FROM public.delivery_partners
   WHERE user_id = v_actor
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery partner profile not found.' USING ERRCODE = 'P0002';
  END IF;

  IF p_is_available IS TRUE AND v_dp.status <> 'active'::public.account_status THEN
    RAISE EXCEPTION 'Only approved and active delivery partners can go online (current status: %).', v_dp.status
      USING ERRCODE = 'P0001';
  END IF;

  UPDATE public.delivery_partners
     SET is_available = COALESCE(p_is_available, FALSE),
         updated_at   = NOW()
   WHERE id = v_dp.id;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor, 'PARTNER_AVAILABILITY_CHANGED', 'delivery_partners', v_dp.id::TEXT,
    jsonb_build_object('is_available', v_dp.is_available, 'status', v_dp.status),
    jsonb_build_object('is_available', COALESCE(p_is_available, FALSE), 'status', v_dp.status)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'partner_id', v_dp.id,
    'status', v_dp.status,
    'is_available', COALESCE(p_is_available, FALSE)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.partner_set_availability(BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.partner_set_availability(BOOLEAN) TO authenticated;

-- 5. Atomic Admin Delivery Partner Review RPC
CREATE OR REPLACE FUNCTION public.review_delivery_partner(
  p_partner_id  UUID,
  p_action      TEXT,
  p_note        TEXT DEFAULT NULL,
  p_home_hub_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor  UUID := (SELECT auth.uid());
  v_action TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note   TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_before public.delivery_partners%ROWTYPE;
  v_after  public.delivery_partners%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_platform_admin() OR public.is_ops_admin()) THEN
    RAISE EXCEPTION 'Only authorised PLAZ ops admins may review delivery partners.'
      USING ERRCODE = '42501';
  END IF;

  IF p_partner_id IS NULL THEN
    RAISE EXCEPTION 'Partner ID is required.' USING ERRCODE = '22004';
  END IF;

  IF v_action NOT IN ('approve', 'reject', 'more_info', 'suspend', 'reactivate') THEN
    RAISE EXCEPTION 'Invalid partner review action: %. Allowed: approve, reject, more_info, suspend, reactivate.',
      COALESCE(p_action, '<null>')
      USING ERRCODE = '22023';
  END IF;

  IF v_action IN ('reject', 'more_info', 'suspend') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_before
    FROM public.delivery_partners
   WHERE id = p_partner_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery partner not found.' USING ERRCODE = 'P0002';
  END IF;

  IF p_home_hub_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.collection_hubs WHERE id = p_home_hub_id
  ) THEN
    RAISE EXCEPTION 'Assigned home hub not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_action IN ('approve', 'reactivate') THEN
    UPDATE public.delivery_partners
       SET status      = 'active'::public.account_status,
           home_hub_id = COALESCE(p_home_hub_id, home_hub_id),
           approved_by = v_actor,
           approved_at = NOW(),
           review_note = v_note,
           updated_at  = NOW()
     WHERE id = p_partner_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.delivery_partners
       SET status       = 'rejected'::public.account_status,
           is_available = FALSE,
           approved_by  = NULL,
           approved_at  = NULL,
           review_note  = v_note,
           updated_at   = NOW()
     WHERE id = p_partner_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'more_info' THEN
    UPDATE public.delivery_partners
       SET status       = 'pending'::public.account_status,
           is_available = FALSE,
           review_note  = v_note,
           updated_at   = NOW()
     WHERE id = p_partner_id
    RETURNING * INTO v_after;
  ELSE
    -- suspend: immediately force offline
    UPDATE public.delivery_partners
       SET status       = 'suspended'::public.account_status,
           is_available = FALSE,
           review_note  = v_note,
           updated_at   = NOW()
     WHERE id = p_partner_id
    RETURNING * INTO v_after;
  END IF;

  INSERT INTO public.notifications (user_id, channel, title, body, data_json)
  VALUES (
    v_after.user_id, 'in_app',
    format('Delivery partner status: %s', v_after.status),
    CASE WHEN v_note IS NOT NULL
      THEN format('Your partner account (%s) was updated (%s). Note: %s', v_after.partner_code, v_action, v_note)
      ELSE format('Your partner account (%s) was updated (%s).', v_after.partner_code, v_action)
    END,
    jsonb_build_object('partner_id', v_after.id, 'action', v_action, 'status', v_after.status)
  );

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor, 'PARTNER_REVIEW_' || upper(v_action), 'delivery_partners', p_partner_id::TEXT,
    jsonb_build_object('status', v_before.status, 'is_available', v_before.is_available, 'home_hub_id', v_before.home_hub_id),
    jsonb_build_object('status', v_after.status, 'is_available', v_after.is_available, 'home_hub_id', v_after.home_hub_id, 'review_note', v_note)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'partner_id', v_after.id,
    'action', v_action,
    'status', v_after.status,
    'is_available', v_after.is_available,
    'home_hub_id', v_after.home_hub_id,
    'review_note', v_after.review_note
  );
END;
$$;
REVOKE ALL ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID) TO authenticated;

-- 6. Harden admin_assign_delivery_partner(): require status = 'active' AND is_available = TRUE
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
  IF v_partner.is_available IS NOT TRUE THEN
    RAISE EXCEPTION 'Delivery partner % is currently offline / unavailable for assignment.', v_partner.partner_code
      USING ERRCODE = 'P0001';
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

-- 7. Note: advance_shipment_status() (00032) and submit_delivery_pod() (00033)
--    both look up public.current_delivery_partner_id(), which now strictly
--    enforces delivery_partners.status = 'active'. Any suspended/pending/rejected
--    partner is therefore immediately blocked from executing either RPC.

DO $$
BEGIN
  IF to_regprocedure('public.partner_set_availability(boolean)') IS NULL
     OR to_regprocedure('public.review_delivery_partner(uuid,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00043]: one or more partner RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00043]: partner security hardening, availability RPC, review RPC, and onboarding columns applied.';
END;
$$;

COMMIT;

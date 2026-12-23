-- =============================================================================
-- PLAZ Migration 00033: Drop-and-Go Proof of Delivery (POD)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Adds:
--   1. public.customer_delivery_authorisations (auditable doorstep consent)
--   2. public.delivery_pod_records (immutable server-validated POD evidence)
--   3. Narrowly scoped pod_verified / pod_record_id on delivery_assignments
--      preserving existing 00018 OTP invariant & 00019 CHECK constraint
--   4. 4 SECURITY DEFINER RPCs (search_path = public, pg_temp):
--      - customer_set_delivery_authorisation(...)
--      - submit_delivery_pod(...)
--      - customer_report_delivery_issue(...)
--      - admin_resolve_delivery_complaint(...)
--
-- Zero payment, refund, wallet, payout, or settlement side effects.
-- =============================================================================

BEGIN;

-- 1. Auditable customer doorstep authorisation table
CREATE TABLE IF NOT EXISTS public.customer_delivery_authorisations (
  id                    UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id              UUID NOT NULL UNIQUE REFERENCES public.orders(id) ON DELETE RESTRICT,
  customer_id           UUID NOT NULL REFERENCES public.customers(id) ON DELETE RESTRICT,
  revision_id           UUID NULL REFERENCES public.order_revisions(id) ON DELETE RESTRICT,
  status                TEXT NOT NULL DEFAULT 'authorised' CHECK (status IN ('authorised', 'revoked')),
  drop_location         TEXT NOT NULL CHECK (length(btrim(drop_location)) >= 5),
  drop_instructions     TEXT NULL,
  acknowledgements_json JSONB NOT NULL,
  consent_version       TEXT NOT NULL DEFAULT 'drop_and_go_v1',
  consented_at          TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at            TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.customer_delivery_authorisations ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.customer_delivery_authorisations FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.customer_delivery_authorisations TO authenticated;

DROP POLICY IF EXISTS delivery_auth_read ON public.customer_delivery_authorisations;
CREATE POLICY delivery_auth_read ON public.customer_delivery_authorisations
  FOR SELECT
  TO authenticated
  USING (
    customer_id = public.current_customer_id()
    OR public.is_ops_admin()
    OR public.has_role('support_agent'::public.plaz_role)
    OR EXISTS (
      SELECT 1 FROM public.logistics_shipments ls
       WHERE ls.order_id = customer_delivery_authorisations.order_id
         AND (
           ls.seller_id = public.current_seller_id()
           OR public.is_hub_manager_for(ls.origin_hub_id)
           OR public.is_hub_manager_for(ls.destination_hub_id)
           OR EXISTS (
             SELECT 1 FROM public.delivery_assignments da
              WHERE da.shipment_id = ls.id
                AND da.delivery_partner_id = public.current_delivery_partner_id()
                AND da.status IN ('assigned', 'accepted', 'picked_up', 'in_transit', 'completed')
           )
         )
    )
  );

-- 2. Immutable Proof of Delivery records
CREATE TABLE IF NOT EXISTS public.delivery_pod_records (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id            UUID NOT NULL UNIQUE REFERENCES public.logistics_shipments(id) ON DELETE RESTRICT,
  order_id               UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  assignment_id          UUID NOT NULL UNIQUE REFERENCES public.delivery_assignments(id) ON DELETE RESTRICT,
  delivery_partner_id    UUID NOT NULL REFERENCES public.delivery_partners(id) ON DELETE RESTRICT,
  evidence_id            UUID NOT NULL UNIQUE REFERENCES public.order_evidence(id) ON DELETE RESTRICT,
  authorisation_id       UUID NOT NULL REFERENCES public.customer_delivery_authorisations(id) ON DELETE RESTRICT,
  gps_latitude           DOUBLE PRECISION NOT NULL CHECK (gps_latitude >= -90 AND gps_latitude <= 90),
  gps_longitude          DOUBLE PRECISION NOT NULL CHECK (gps_longitude >= -180 AND gps_longitude <= 180),
  delivery_note          TEXT NULL,
  drop_location_snapshot TEXT NOT NULL,
  submitted_by_user_id   UUID NOT NULL REFERENCES public.users(id) ON DELETE RESTRICT,
  delivered_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.delivery_pod_records ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.delivery_pod_records FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.delivery_pod_records TO authenticated;

DROP POLICY IF EXISTS delivery_pod_read ON public.delivery_pod_records;
CREATE POLICY delivery_pod_read ON public.delivery_pod_records
  FOR SELECT
  TO authenticated
  USING (
    public.customer_owns_order(order_id)
    OR delivery_partner_id = public.current_delivery_partner_id()
    OR public.is_ops_admin()
    OR public.has_role('support_agent'::public.plaz_role)
    OR EXISTS (
      SELECT 1 FROM public.logistics_shipments ls
       WHERE ls.id = delivery_pod_records.shipment_id
         AND (
           ls.seller_id = public.current_seller_id()
           OR public.is_hub_manager_for(ls.origin_hub_id)
           OR public.is_hub_manager_for(ls.destination_hub_id)
         )
    )
  );

-- 3. Narrowly scoped POD columns on delivery_assignments (preserves OTP columns & history)
ALTER TABLE public.delivery_assignments
  ADD COLUMN IF NOT EXISTS pod_verified BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS pod_record_id UUID NULL REFERENCES public.delivery_pod_records(id) ON DELETE RESTRICT;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS chk_assignment_completed_otp;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT chk_assignment_completed_otp
  CHECK (
    status <> 'completed'
    OR (
      (delivery_otp_verified = TRUE OR (pod_verified = TRUE AND pod_record_id IS NOT NULL))
      AND completed_at IS NOT NULL
    )
  ) NOT VALID;

-- Preserve 00018 guard trigger; verify immutable delivery_pod_records row directly (zero custom GUC!)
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

    -- Allow one-time POD completion ONLY when a matching immutable delivery_pod_records row
    -- already exists for this exact assignment, shipment, and partner, and no other
    -- privileged identity/payout/OTP fields are altered.
    IF OLD.pod_verified = FALSE
       AND NEW.pod_verified = TRUE
       AND NEW.pod_record_id IS NOT NULL
       AND NEW.status = 'completed'
       AND NEW.completed_at IS NOT NULL
       AND NEW.shipment_id IS NOT DISTINCT FROM OLD.shipment_id
       AND NEW.delivery_partner_id IS NOT DISTINCT FROM OLD.delivery_partner_id
       AND NEW.assignment_type IS NOT DISTINCT FROM OLD.assignment_type
       AND NEW.hub_id IS NOT DISTINCT FROM OLD.hub_id
       AND NEW.assigned_by IS NOT DISTINCT FROM OLD.assigned_by
       AND NEW.partner_payout_inr IS NOT DISTINCT FROM OLD.partner_payout_inr
       AND NEW.delivery_otp_verified IS NOT DISTINCT FROM OLD.delivery_otp_verified
       AND EXISTS (
         SELECT 1 FROM public.delivery_pod_records dpr
          WHERE dpr.id = NEW.pod_record_id
            AND dpr.assignment_id = OLD.id
            AND dpr.shipment_id = OLD.shipment_id
            AND dpr.delivery_partner_id = OLD.delivery_partner_id
       ) THEN
      RETURN NEW;
    END IF;

    IF public.is_hub_manager_for(OLD.hub_id) THEN
      IF NEW.partner_payout_inr IS DISTINCT FROM OLD.partner_payout_inr
         OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified
         OR NEW.pod_verified IS DISTINCT FROM OLD.pod_verified
         OR NEW.pod_record_id IS DISTINCT FROM OLD.pod_record_id THEN
        RAISE EXCEPTION 'Hub managers cannot modify payout amounts, OTP, or POD verification status.';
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
       OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified
       OR NEW.pod_verified IS DISTINCT FROM OLD.pod_verified
       OR NEW.pod_record_id IS DISTINCT FROM OLD.pod_record_id THEN
      RAISE EXCEPTION 'Delivery partners cannot modify assignment identity, payout, OTP, or POD verification fields.';
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status THEN
      IF NEW.status = 'completed' AND NOT (OLD.delivery_otp_verified OR OLD.pod_verified) THEN
        RAISE EXCEPTION 'Assignment cannot be marked completed without server-verified delivery OTP or POD.';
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

-- 4. Customer doorstep authorisation RPC
CREATE OR REPLACE FUNCTION public.customer_set_delivery_authorisation(
  p_order_id                 UUID,
  p_drop_location            TEXT,
  p_drop_instructions        TEXT,
  p_ack_leave_parcel         BOOLEAN,
  p_ack_no_wait              BOOLEAN,
  p_ack_notify_after         BOOLEAN,
  p_ack_accessible_location  BOOLEAN,
  p_ack_unattended_risks     BOOLEAN,
  p_revision_id              UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_cust_id    UUID;
  v_ord        public.orders%ROWTYPE;
  v_loc        TEXT := btrim(COALESCE(p_drop_location, ''));
  v_inst       TEXT := NULLIF(btrim(COALESCE(p_drop_instructions, '')), '');
  v_auth_id    UUID;
  v_acks       JSONB;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_cust_id := public.current_customer_id();
  IF v_cust_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated customer profile not found.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ord.customer_id <> v_cust_id THEN
    RAISE EXCEPTION 'Access denied: order does not belong to customer.' USING ERRCODE = '42501';
  END IF;
  IF v_ord.status IN ('delivered'::public.order_status, 'cancelled'::public.order_status) THEN
    RAISE EXCEPTION 'Delivery authorisation cannot be modified after order is %.', v_ord.status USING ERRCODE = '22023';
  END IF;

  IF p_revision_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.order_revisions r
     WHERE r.id = p_revision_id
       AND r.order_id = p_order_id
       AND r.status = 'accepted'
  ) THEN
    RAISE EXCEPTION 'Referenced order revision does not belong to this order or is not accepted.' USING ERRCODE = '22023';
  END IF;

  IF length(v_loc) < 5 THEN
    RAISE EXCEPTION 'Drop location description (min 5 characters) is required.' USING ERRCODE = '22023';
  END IF;

  IF NOT (
    COALESCE(p_ack_leave_parcel, FALSE)
    AND COALESCE(p_ack_no_wait, FALSE)
    AND COALESCE(p_ack_notify_after, FALSE)
    AND COALESCE(p_ack_accessible_location, FALSE)
    AND COALESCE(p_ack_unattended_risks, FALSE)
  ) THEN
    RAISE EXCEPTION 'All 5 doorstep Drop-and-Go acknowledgements must be accepted.' USING ERRCODE = '22023';
  END IF;

  v_acks := jsonb_build_object(
    'leave_parcel_at_drop_location', TRUE,
    'availability_not_required', TRUE,
    'notify_after_delivery', TRUE,
    'suitable_accessible_location', TRUE,
    'unattended_delivery_risks_accepted', TRUE
  );

  INSERT INTO public.customer_delivery_authorisations (
    order_id, customer_id, revision_id, status, drop_location, drop_instructions,
    acknowledgements_json, consent_version, consented_at, updated_at
  ) VALUES (
    p_order_id, v_cust_id, p_revision_id, 'authorised', v_loc, v_inst,
    v_acks, 'drop_and_go_v1', NOW(), NOW()
  )
  ON CONFLICT (order_id) DO UPDATE SET
    revision_id           = EXCLUDED.revision_id,
    status                = 'authorised',
    drop_location         = EXCLUDED.drop_location,
    drop_instructions     = EXCLUDED.drop_instructions,
    acknowledgements_json = EXCLUDED.acknowledgements_json,
    consent_version       = EXCLUDED.consent_version,
    consented_at          = NOW(),
    updated_at            = NOW()
  RETURNING id INTO v_auth_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'DELIVERY_AUTHORISATION_RECORDED', 'customer_delivery_authorisations', v_auth_id::TEXT,
    jsonb_build_object('order_id', p_order_id, 'drop_location', v_loc, 'consent_version', 'drop_and_go_v1', 'status', 'authorised')
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'authorisation_id', v_auth_id,
    'order_id', p_order_id,
    'status', 'authorised',
    'consent_version', 'drop_and_go_v1'
  );
END;
$$;
REVOKE ALL ON FUNCTION public.customer_set_delivery_authorisation(UUID, TEXT, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_set_delivery_authorisation(UUID, TEXT, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, UUID) TO authenticated;

-- 5. Authoritative server-side Drop-and-Go POD submission RPC
CREATE OR REPLACE FUNCTION public.submit_delivery_pod(
  p_shipment_id   UUID,
  p_evidence_id   UUID,
  p_gps_latitude  DOUBLE PRECISION,
  p_gps_longitude DOUBLE PRECISION,
  p_delivery_note TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_partner_id UUID;
  v_ship       public.logistics_shipments%ROWTYPE;
  v_assign     public.delivery_assignments%ROWTYPE;
  v_auth       public.customer_delivery_authorisations%ROWTYPE;
  v_ev         public.order_evidence%ROWTYPE;
  v_pod_id     UUID;
  v_note       TEXT := NULLIF(btrim(COALESCE(p_delivery_note, '')), '');
  v_cust_uid   UUID;
  v_ord_num    TEXT;
  v_now        TIMESTAMPTZ := NOW();
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_partner_id := public.current_delivery_partner_id();
  IF v_partner_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated delivery partner profile not found.' USING ERRCODE = '42501';
  END IF;

  -- Serialize concurrent POD submissions for the same shipment
  SELECT * INTO v_ship FROM public.logistics_shipments WHERE id = p_shipment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Shipment not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_ship.status = 'delivered'::public.shipment_status
     OR EXISTS (SELECT 1 FROM public.delivery_pod_records WHERE shipment_id = p_shipment_id) THEN
    RAISE EXCEPTION 'Delivery POD has already been completed for this shipment.' USING ERRCODE = '22023';
  END IF;

  IF v_ship.status NOT IN ('received_at_destination_hub'::public.shipment_status, 'in_transit'::public.shipment_status, 'out_for_delivery'::public.shipment_status) THEN
    RAISE EXCEPTION 'Shipment is not in a deliverable state (current: %).', v_ship.status USING ERRCODE = '22023';
  END IF;

  -- Validate active assignment owned by authenticated partner
  SELECT * INTO v_assign
    FROM public.delivery_assignments
   WHERE shipment_id = p_shipment_id
     AND delivery_partner_id = v_partner_id
     AND status IN ('assigned', 'accepted', 'picked_up', 'in_transit')
   ORDER BY created_at DESC
   LIMIT 1
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Access denied: no active assignment for this partner on shipment.' USING ERRCODE = '42501';
  END IF;

  -- Validate customer doorstep authorisation
  SELECT * INTO v_auth
    FROM public.customer_delivery_authorisations
   WHERE order_id = v_ship.order_id
     AND status = 'authorised'
   FOR SHARE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Customer doorstep Drop-and-Go authorisation is missing for this order.' USING ERRCODE = '22023';
  END IF;

  -- Validate GPS coordinates (supporting evidence only; never claimed as sole proof)
  IF p_gps_latitude IS NULL OR p_gps_longitude IS NULL
     OR p_gps_latitude = 'NaN'::DOUBLE PRECISION OR p_gps_longitude = 'NaN'::DOUBLE PRECISION
     OR p_gps_latitude < -90 OR p_gps_latitude > 90
     OR p_gps_longitude < -180 OR p_gps_longitude > 180 THEN
    RAISE EXCEPTION 'Valid GPS latitude (-90..90) and longitude (-180..180) are required.' USING ERRCODE = '22023';
  END IF;

  -- Validate uploaded delivery photograph (fail-closed scan + ownership + no reuse)
  IF p_evidence_id IS NULL THEN
    RAISE EXCEPTION 'Delivery photograph evidence ID is required.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ev FROM public.order_evidence WHERE id = p_evidence_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery photograph evidence record not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ev.bucket_name <> 'order-evidence' OR v_ev.stage <> 'delivery_pod'::public.order_evidence_stage THEN
    RAISE EXCEPTION 'Evidence must be a delivery_pod upload in the private order-evidence bucket.' USING ERRCODE = '22023';
  END IF;
  IF v_ev.mime_type NOT IN ('image/jpeg', 'image/png', 'image/webp') THEN
    RAISE EXCEPTION 'Delivery proof must be an image (JPEG, PNG, or WebP).' USING ERRCODE = '22023';
  END IF;
  IF v_ev.uploaded_by <> v_actor THEN
    RAISE EXCEPTION 'Access denied: delivery photograph must be uploaded by the authenticated partner.' USING ERRCODE = '42501';
  END IF;
  IF v_ev.order_id <> v_ship.order_id THEN
    RAISE EXCEPTION 'Evidence belongs to a different order.' USING ERRCODE = '22023';
  END IF;
  IF v_ev.shipment_id IS NOT NULL AND v_ev.shipment_id <> p_shipment_id THEN
    RAISE EXCEPTION 'Evidence belongs to a different shipment.' USING ERRCODE = '22023';
  END IF;
  IF v_ev.assignment_id IS NOT NULL AND v_ev.assignment_id <> v_assign.id THEN
    RAISE EXCEPTION 'Evidence belongs to a different delivery assignment.' USING ERRCODE = '22023';
  END IF;
  IF v_ev.scan_status <> 'clean'::public.media_scan_status THEN
    RAISE EXCEPTION 'Delivery photograph must pass malware scan before POD completion (current: %).', v_ev.scan_status
      USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM public.delivery_pod_records WHERE evidence_id = p_evidence_id) THEN
    RAISE EXCEPTION 'Evidence photograph has already been used for another POD record.' USING ERRCODE = '22023';
  END IF;

  -- Insert immutable POD record with server-generated timestamp
  INSERT INTO public.delivery_pod_records (
    shipment_id, order_id, assignment_id, delivery_partner_id,
    evidence_id, authorisation_id, gps_latitude, gps_longitude,
    delivery_note, drop_location_snapshot, submitted_by_user_id, delivered_at
  ) VALUES (
    p_shipment_id, v_ship.order_id, v_assign.id, v_partner_id,
    p_evidence_id, v_auth.id, p_gps_latitude, p_gps_longitude,
    v_note, v_auth.drop_location, v_actor, v_now
  ) RETURNING id INTO v_pod_id;

  -- Link evidence and expose strictly to authorised order customer
  UPDATE public.order_evidence
     SET shipment_id      = p_shipment_id,
         assignment_id    = v_assign.id,
         customer_visible = TRUE
   WHERE id = p_evidence_id;

  -- Complete assignment; trigger verifies the immutable delivery_pod_records row inserted above
  UPDATE public.delivery_assignments
     SET status        = 'completed',
         pod_verified  = TRUE,
         pod_record_id = v_pod_id,
         completed_at  = v_now
   WHERE id = v_assign.id;

  -- Update shipment & order items
  UPDATE public.logistics_shipments
     SET status       = 'delivered'::public.shipment_status,
         delivered_at = v_now
   WHERE id = p_shipment_id;

  UPDATE public.order_items
     SET fulfilment_status = 'delivered'::public.order_status,
         delivered_at      = v_now
   WHERE order_id = v_ship.order_id
     AND seller_id = v_ship.seller_id
     AND fulfilment_status <> 'cancelled'::public.order_status;

  IF NOT EXISTS (
    SELECT 1 FROM public.order_items
     WHERE order_id = v_ship.order_id
       AND fulfilment_status NOT IN ('delivered'::public.order_status, 'cancelled'::public.order_status)
  ) THEN
    UPDATE public.orders
       SET status       = 'delivered'::public.order_status,
           delivered_at = v_now
     WHERE id = v_ship.order_id;
  END IF;

  -- Immutable custody ledger entry
  INSERT INTO public.shipment_custody_events (
    shipment_id, assignment_id, hub_id, actor_user_id, actor_role,
    from_status, to_status, note
  ) VALUES (
    p_shipment_id, v_assign.id, v_assign.hub_id, v_actor, 'delivery_partner',
    v_ship.status, 'delivered'::public.shipment_status,
    COALESCE(v_note, 'Drop-and-Go POD submitted at ' || v_auth.drop_location)
  );

  -- Customer in-app notification with order ref, timestamp, photo evidence id, and issue reporting option
  SELECT c.user_id, o.order_number INTO v_cust_uid, v_ord_num
    FROM public.orders o
    JOIN public.customers c ON c.id = o.customer_id
   WHERE o.id = v_ship.order_id;

  IF v_cust_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_uid, 'in_app',
      'Order delivered (Drop-and-Go)',
      format('Order %s was left at "%s" at %s. View delivery photo or report an issue in My Orders.', v_ord_num, v_auth.drop_location, to_char(v_now AT TIME ZONE 'Asia/Kolkata', 'YYYY-MM-DD HH24:MI IST')),
      jsonb_build_object(
        'order_id', v_ship.order_id,
        'order_number', v_ord_num,
        'shipment_id', p_shipment_id,
        'pod_record_id', v_pod_id,
        'evidence_id', p_evidence_id,
        'drop_location', v_auth.drop_location,
        'delivery_note', v_note,
        'delivered_at', v_now,
        'report_issue_path', '/orders'
      )
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'DELIVERY_POD_COMPLETED', 'delivery_pod_records', v_pod_id::TEXT,
    jsonb_build_object('shipment_status', v_ship.status, 'assignment_status', v_assign.status),
    jsonb_build_object(
      'shipment_id', p_shipment_id,
      'order_id', v_ship.order_id,
      'assignment_id', v_assign.id,
      'evidence_id', p_evidence_id,
      'authorisation_id', v_auth.id,
      'gps_latitude', p_gps_latitude,
      'gps_longitude', p_gps_longitude,
      'delivered_at', v_now
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'pod_record_id', v_pod_id,
    'shipment_id', p_shipment_id,
    'order_id', v_ship.order_id,
    'delivered_at', v_now,
    'status', 'delivered'
  );
END;
$$;
REVOKE ALL ON FUNCTION public.submit_delivery_pod(UUID, UUID, DOUBLE PRECISION, DOUBLE PRECISION, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.submit_delivery_pod(UUID, UUID, DOUBLE PRECISION, DOUBLE PRECISION, TEXT) TO authenticated;

-- 6. Customer delivery complaint RPC (reuses public.complaints; zero financial side effects)
CREATE OR REPLACE FUNCTION public.customer_report_delivery_issue(
  p_order_id    UUID,
  p_issue_type  TEXT,
  p_description TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_cust_id    UUID;
  v_ord        public.orders%ROWTYPE;
  v_desc       TEXT := btrim(COALESCE(p_description, ''));
  v_ticket     TEXT;
  v_comp_id    UUID;
  v_subject    TEXT;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_cust_id := public.current_customer_id();
  IF v_cust_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated customer profile not found.' USING ERRCODE = '42501';
  END IF;

  IF p_issue_type NOT IN ('parcel_not_received', 'wrong_drop_location', 'missing_items', 'damaged_parcel', 'other') THEN
    RAISE EXCEPTION 'Invalid delivery issue type: %.', p_issue_type USING ERRCODE = '22023';
  END IF;
  IF length(v_desc) < 5 THEN
    RAISE EXCEPTION 'Issue description (min 5 characters) is required.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_ord.customer_id <> v_cust_id THEN
    RAISE EXCEPTION 'Access denied: order does not belong to customer.' USING ERRCODE = '42501';
  END IF;

  v_ticket := 'DLV-' || to_char(NOW() AT TIME ZONE 'Asia/Kolkata', 'YYYYMMDD') || '-' || upper(substring(replace(gen_random_uuid()::TEXT, '-', ''), 1, 6));
  v_subject := 'Delivery issue: ' || replace(p_issue_type, '_', ' ');

  INSERT INTO public.complaints (
    ticket_number, order_id, customer_id, category, priority, subject, description, status
  ) VALUES (
    v_ticket, p_order_id, v_cust_id, 'delivery',
    CASE WHEN p_issue_type IN ('parcel_not_received', 'damaged_parcel') THEN 'high' ELSE 'normal' END,
    v_subject, v_desc, 'open'
  ) RETURNING id INTO v_comp_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'DELIVERY_COMPLAINT_CREATED', 'complaints', v_comp_id::TEXT,
    jsonb_build_object('order_id', p_order_id, 'ticket_number', v_ticket, 'issue_type', p_issue_type)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'complaint_id', v_comp_id,
    'ticket_number', v_ticket,
    'status', 'open'
  );
END;
$$;
REVOKE ALL ON FUNCTION public.customer_report_delivery_issue(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_report_delivery_issue(UUID, TEXT, TEXT) TO authenticated;

-- 7. Admin delivery complaint resolution RPC (zero automatic refunds or financial mutations)
CREATE OR REPLACE FUNCTION public.admin_resolve_delivery_complaint(
  p_complaint_id      UUID,
  p_resolution_status public.complaint_status,
  p_resolution_notes  TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor    UUID := (SELECT auth.uid());
  v_comp     public.complaints%ROWTYPE;
  v_notes    TEXT := btrim(COALESCE(p_resolution_notes, ''));
  v_cust_uid UUID;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('support_agent'::public.plaz_role)) THEN
    RAISE EXCEPTION 'Only authorised ops admins or support agents may resolve delivery complaints.' USING ERRCODE = '42501';
  END IF;
  IF length(v_notes) < 10 THEN
    RAISE EXCEPTION 'Resolution notes (min 10 characters) are mandatory.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_comp FROM public.complaints WHERE id = p_complaint_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Complaint not found.' USING ERRCODE = 'P0002';
  END IF;

  UPDATE public.complaints
     SET status           = p_resolution_status,
         assigned_to      = COALESCE(assigned_to, v_actor),
         resolution_notes = v_notes,
         resolved_at      = CASE WHEN p_resolution_status IN ('resolved', 'closed') THEN NOW() ELSE resolved_at END,
         updated_at       = NOW()
   WHERE id = p_complaint_id;

  SELECT user_id INTO v_cust_uid FROM public.customers WHERE id = v_comp.customer_id;
  IF v_cust_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_uid, 'in_app',
      format('Delivery ticket %s updated', v_comp.ticket_number),
      format('Status: %s. %s', p_resolution_status, v_notes),
      jsonb_build_object('complaint_id', p_complaint_id, 'ticket_number', v_comp.ticket_number, 'status', p_resolution_status)
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'DELIVERY_COMPLAINT_RESOLVED', 'complaints', p_complaint_id::TEXT,
    jsonb_build_object('status', v_comp.status),
    jsonb_build_object('status', p_resolution_status, 'resolution_notes', v_notes)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'complaint_id', p_complaint_id,
    'status', p_resolution_status
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_resolve_delivery_complaint(UUID, public.complaint_status, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_resolve_delivery_complaint(UUID, public.complaint_status, TEXT) TO authenticated;

DO $$
BEGIN
  IF to_regclass('public.customer_delivery_authorisations') IS NULL
     OR to_regclass('public.delivery_pod_records') IS NULL
     OR to_regprocedure('public.customer_set_delivery_authorisation(uuid,text,text,boolean,boolean,boolean,boolean,boolean,uuid)') IS NULL
     OR to_regprocedure('public.submit_delivery_pod(uuid,uuid,double precision,double precision,text)') IS NULL
     OR to_regprocedure('public.customer_report_delivery_issue(uuid,text,text)') IS NULL
     OR to_regprocedure('public.admin_resolve_delivery_complaint(uuid,public.complaint_status,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00033]: one or more Drop-and-Go POD objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00033]: Drop-and-Go POD tables, OTP/POD guard update, and 4 RPCs created.';
END;
$$;

COMMIT;

-- =============================================================================
-- Rollback for PLAZ Migration 00048 (F12.15.2)
-- Restores 00044 register_delivery_partner() and 00047 review_seller_document().
-- Local rollback script ONLY — NOT executed against Staging or Production.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.register_delivery_partner(
  p_partner_type           TEXT,
  p_vehicle_type           TEXT,
  p_vehicle_registration   TEXT DEFAULT NULL,
  p_has_cold_box           BOOLEAN DEFAULT FALSE,
  p_capacity_kg            NUMERIC DEFAULT NULL,
  p_business_name          TEXT DEFAULT NULL,
  p_driving_licence_masked TEXT DEFAULT NULL,
  p_emergency_contact      TEXT DEFAULT NULL,
  p_operating_postal_codes TEXT[] DEFAULT NULL,
  p_home_hub_id            UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor UUID := (SELECT auth.uid());
  v_code  TEXT;
  v_dp    public.delivery_partners%ROWTYPE;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_partner_type NOT IN ('individual', 'fleet_operator', 'logistics_company') THEN
    RAISE EXCEPTION 'Invalid partner_type: %.', COALESCE(p_partner_type, '<null>') USING ERRCODE = '22023';
  END IF;
  IF length(btrim(COALESCE(p_vehicle_type, ''))) < 2 THEN
    RAISE EXCEPTION 'Vehicle type is required.' USING ERRCODE = '22023';
  END IF;
  IF p_partner_type IN ('fleet_operator', 'logistics_company')
     AND length(btrim(COALESCE(p_business_name, ''))) < 2 THEN
    RAISE EXCEPTION 'Business name is required for fleet/logistics companies.' USING ERRCODE = '22023';
  END IF;
  IF p_capacity_kg IS NOT NULL AND p_capacity_kg <= 0 THEN
    RAISE EXCEPTION 'Vehicle/fleet capacity must be positive.' USING ERRCODE = '22023';
  END IF;
  IF p_home_hub_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.collection_hubs WHERE id = p_home_hub_id AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Selected home hub does not exist or is inactive.' USING ERRCODE = 'P0002';
  END IF;
  IF EXISTS (SELECT 1 FROM public.delivery_partners WHERE user_id = v_actor) THEN
    RAISE EXCEPTION 'A delivery partner application already exists for this user.' USING ERRCODE = '23505';
  END IF;

  v_code := 'DP-' || upper(substring(replace(gen_random_uuid()::TEXT, '-', ''), 1, 8));

  INSERT INTO public.delivery_partners (
    user_id, partner_code, partner_type, business_name, home_hub_id,
    vehicle_type, vehicle_registration, has_cold_box, capacity_kg,
    driving_licence_masked, emergency_contact, operating_postal_codes,
    status, is_available
  ) VALUES (
    v_actor, v_code, p_partner_type, NULLIF(btrim(COALESCE(p_business_name, '')), ''), p_home_hub_id,
    btrim(p_vehicle_type), NULLIF(upper(btrim(COALESCE(p_vehicle_registration, ''))), ''),
    COALESCE(p_has_cold_box, FALSE), p_capacity_kg,
    NULLIF(btrim(COALESCE(p_driving_licence_masked, '')), ''),
    NULLIF(btrim(COALESCE(p_emergency_contact, '')), ''),
    p_operating_postal_codes,
    'pending'::public.account_status, FALSE
  ) RETURNING * INTO v_dp;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor, 'PARTNER_REGISTERED', 'delivery_partners', v_dp.id::TEXT,
    jsonb_build_object(
      'partner_code', v_dp.partner_code,
      'partner_type', v_dp.partner_type,
      'vehicle_type', v_dp.vehicle_type,
      'home_hub_id', v_dp.home_hub_id,
      'status', v_dp.status
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'partner_id', v_dp.id,
    'partner_code', v_dp.partner_code,
    'partner_type', v_dp.partner_type,
    'status', v_dp.status,
    'is_available', v_dp.is_available
  );
END;
$$;
REVOKE ALL ON FUNCTION public.register_delivery_partner(TEXT, TEXT, TEXT, BOOLEAN, NUMERIC, TEXT, TEXT, TEXT, TEXT[], UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_delivery_partner(TEXT, TEXT, TEXT, BOOLEAN, NUMERIC, TEXT, TEXT, TEXT, TEXT[], UUID) TO authenticated;

CREATE OR REPLACE FUNCTION public.review_seller_document(
  p_document_id UUID,
  p_action      TEXT,
  p_note        TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_action     TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note       TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_before     public.seller_documents%ROWTYPE;
  v_after      public.seller_documents%ROWTYPE;
  v_seller_uid UUID;
BEGIN
  IF v_actor IS NULL OR NOT (
    public.is_platform_admin()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  ) THEN
    RAISE EXCEPTION 'Only authorised PLAZ reviewers may review seller documents.'
      USING ERRCODE = '42501';
  END IF;
  IF p_document_id IS NULL THEN
    RAISE EXCEPTION 'Document ID is required.' USING ERRCODE = '22004';
  END IF;
  IF v_action NOT IN ('approve', 'reject', 'more_info') THEN
    RAISE EXCEPTION 'Invalid document review action: %.', COALESCE(p_action, '<null>')
      USING ERRCODE = '22023';
  END IF;
  IF v_action IN ('reject', 'more_info') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_before FROM public.seller_documents WHERE id = p_document_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Seller document not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT user_id INTO v_seller_uid FROM public.sellers WHERE id = v_before.seller_id;
  IF v_seller_uid IS NOT NULL AND v_seller_uid = v_actor THEN
    RAISE EXCEPTION 'Sellers cannot review or approve their own documents.'
      USING ERRCODE = '42501';
  END IF;

  IF v_action = 'approve' THEN
    IF v_before.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
      RAISE EXCEPTION 'Seller document cannot be approved until malware scan_status is clean (current: %).',
        v_before.scan_status
        USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.seller_documents
       SET status = 'approved'::public.verification_status, rejection_reason = NULL, reviewed_by = v_actor, reviewed_at = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.seller_documents
       SET status = 'rejected'::public.verification_status, rejection_reason = v_note, reviewed_by = v_actor, reviewed_at = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSE
    UPDATE public.seller_documents
       SET status = 'under_review'::public.verification_status, rejection_reason = v_note, reviewed_by = v_actor, reviewed_at = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  END IF;

  IF v_seller_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_seller_uid, 'in_app',
      format('Seller document %s: %s', v_after.document_type, v_after.status),
      COALESCE(v_note, format('Document %s (v%s) is now %s.', v_after.document_type, v_after.version, v_after.status)),
      jsonb_build_object(
        'category', 'seller_review', 'event_type', 'seller_document.reviewed', 'deep_link', '/seller/kyc',
        'seller_id', v_after.seller_id, 'document_id', v_after.id, 'document_type', v_after.document_type, 'status', v_after.status
      )
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'SELLER_DOC_REVIEW_' || upper(v_action), 'seller_documents', p_document_id::TEXT,
    jsonb_build_object('status', v_before.status, 'scan_status', v_before.scan_status),
    jsonb_build_object('status', v_after.status, 'scan_status', v_after.scan_status, 'note', v_note)
  );

  RETURN jsonb_build_object(
    'ok', TRUE, 'document_id', v_after.id, 'seller_id', v_after.seller_id,
    'document_type', v_after.document_type, 'status', v_after.status, 'scan_status', v_after.scan_status, 'version', v_after.version
  );
END;
$$;
REVOKE ALL ON FUNCTION public.review_seller_document(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_seller_document(UUID, TEXT, TEXT) TO authenticated;

-- Restore 00041 guard_seller_document_columns()
CREATE OR REPLACE FUNCTION public.guard_seller_document_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_prev_seller  UUID;
  v_prev_version INT;
BEGIN
  IF TG_OP = 'INSERT' THEN
    IF NEW.replaces_document_id IS NULL THEN
      NEW.version := 1;
    ELSE
      SELECT seller_id, version
        INTO v_prev_seller, v_prev_version
        FROM public.seller_documents
       WHERE id = NEW.replaces_document_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Referenced replaces_document_id does not exist.'
          USING ERRCODE = 'P0002';
      END IF;
      IF v_prev_seller <> NEW.seller_id THEN
        RAISE EXCEPTION 'Cross-seller document replacement is forbidden.'
          USING ERRCODE = '42501';
      END IF;
      NEW.version := v_prev_version + 1;
    END IF;
  END IF;

  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending';
      NEW.status := 'pending';
      NEW.legal_restriction_status := 'none';
      NEW.reviewed_by := NULL;
      NEW.reviewed_at := NULL;
      NEW.rejection_reason := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status
         OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum THEN
        RAISE EXCEPTION 'Only the trusted malware scanner service may modify scan_status or sha256_checksum.'
          USING ERRCODE = '42501';
      END IF;
      IF NEW.replaces_document_id IS DISTINCT FROM OLD.replaces_document_id
         OR NEW.version IS DISTINCT FROM OLD.version THEN
        RAISE EXCEPTION 'Document version lineage (replaces_document_id, version) is immutable after submission.'
          USING ERRCODE = '42501';
      END IF;
      IF NOT (
        public.has_role('super_admin') OR public.has_role('admin')
        OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
      ) THEN
        RAISE EXCEPTION 'Only authorised compliance/admin reviewers may update seller_documents.'
          USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  IF NEW.status = 'approved'::public.verification_status
     AND NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
    RAISE EXCEPTION 'Seller document cannot be approved until malware scan_status is clean (current: %).',
      COALESCE(NEW.scan_status::TEXT, 'null')
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_seller_document_columns() FROM PUBLIC, anon, authenticated;

COMMIT;

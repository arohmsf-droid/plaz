-- =============================================================================
-- Migration 00051: Security Hardening & P2 Remediation
-- Phase: F12.38 — LOCAL ONLY (NOT applied to Staging or Production)
--
-- Addresses:
--   - F36-P2-01: Self-review prevention on review_partner_document() &
--                review_delivery_partner() (SQLSTATE 42501).
--   - F36-P2-02: Strict idempotency key validation (no silent NULL coercion or
--                trimming; SQLSTATE 22023) + p_document_id IS NULL (22004).
--   - F36-P2-03: Clean-scan CHECK constraints (NOT VALID), authenticated
--                scan_status/sha256_checksum lock on 4 media triggers, and
--                clean-scan enforcement on direct Storage SELECT policies
--                (preserving pending-partner own-doc read on clean docs and
--                keeping /originals/inspections/ operational).
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. F36-P2-02: Tighten review_request_idempotency CHECK constraint
-- -----------------------------------------------------------------------------
ALTER TABLE public.review_request_idempotency
  DROP CONSTRAINT IF EXISTS review_request_idempotency_idempotency_key_check;

ALTER TABLE public.review_request_idempotency
  ADD CONSTRAINT review_request_idempotency_idempotency_key_check
  CHECK (
    length(idempotency_key) BETWEEN 8 AND 128
    AND idempotency_key = btrim(idempotency_key)
    AND idempotency_key !~ '^[[:space:]]|[[:space:]]$'
    AND idempotency_key !~ '[[:cntrl:]]'
  );

-- -----------------------------------------------------------------------------
-- 2. F36-P2-01 & F36-P2-02: Harden review_partner_document() (exact 4-arg sig)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.review_partner_document(
  p_document_id     UUID,
  p_action          TEXT,
  p_note            TEXT DEFAULT NULL,
  p_idempotency_key TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor        UUID := (SELECT auth.uid());
  v_action       TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note         TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_key          TEXT := p_idempotency_key;
  v_payload_hash TEXT;
  v_existing     public.review_request_idempotency%ROWTYPE;
  v_before       public.partner_documents%ROWTYPE;
  v_after        public.partner_documents%ROWTYPE;
  v_dp_uid       UUID;
  v_audit_id     UUID;
  v_notif_idem   TEXT;
  v_response     JSONB;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_platform_admin() OR public.is_ops_admin() OR public.is_verification_staff()) THEN
    RAISE EXCEPTION 'Only authorised PLAZ reviewers may review partner documents.' USING ERRCODE = '42501';
  END IF;
  IF p_document_id IS NULL THEN
    RAISE EXCEPTION 'Document ID is required.' USING ERRCODE = '22004';
  END IF;
  IF v_action NOT IN ('approve', 'reject', 'more_info') THEN
    RAISE EXCEPTION 'Invalid document review action: %.', COALESCE(p_action, '<null>') USING ERRCODE = '22023';
  END IF;
  IF v_action IN ('reject', 'more_info') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action USING ERRCODE = '22023';
  END IF;

  IF p_idempotency_key IS NOT NULL THEN
    IF btrim(p_idempotency_key) = '' OR p_idempotency_key ~ '^[[:space:]]*$' THEN
      RAISE EXCEPTION 'Idempotency key must not be empty or whitespace-only.' USING ERRCODE = '22023';
    END IF;
    IF p_idempotency_key <> btrim(p_idempotency_key)
       OR p_idempotency_key ~ '^[[:space:]]|[[:space:]]$'
       OR p_idempotency_key ~ '[[:cntrl:]]' THEN
      RAISE EXCEPTION 'Idempotency key must not contain leading/trailing whitespace or control characters.' USING ERRCODE = '22023';
    END IF;
    IF length(p_idempotency_key) NOT BETWEEN 8 AND 128 THEN
      RAISE EXCEPTION 'Idempotency key must be between 8 and 128 characters.' USING ERRCODE = '22023';
    END IF;

    v_payload_hash := encode(
      extensions.digest(
        convert_to(v_action || '|' || COALESCE(v_note, ''), 'UTF8'),
        'sha256'
      ),
      'hex'
    );
    PERFORM pg_advisory_xact_lock(
      hashtextextended(v_actor::TEXT || '|review_partner_document|' || p_document_id::TEXT || '|' || v_key, 0)
    );
    SELECT * INTO v_existing
      FROM public.review_request_idempotency
     WHERE actor_user_id = v_actor
       AND operation_type = 'review_partner_document'
       AND target_id = p_document_id
       AND idempotency_key = v_key;
    IF FOUND THEN
      IF v_existing.payload_hash <> v_payload_hash THEN
        RAISE EXCEPTION 'Idempotency key reuse with a different request payload is forbidden.' USING ERRCODE = '22023';
      END IF;
      RETURN v_existing.response_json || jsonb_build_object('replayed', TRUE);
    END IF;
  END IF;

  SELECT * INTO v_before FROM public.partner_documents WHERE id = p_document_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Partner document not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT user_id INTO v_dp_uid FROM public.delivery_partners WHERE id = v_before.partner_id;
  IF v_dp_uid IS NOT NULL AND v_dp_uid = v_actor THEN
    RAISE EXCEPTION 'Delivery partners cannot review or approve their own documents.' USING ERRCODE = '42501';
  END IF;

  IF v_action = 'approve' THEN
    IF v_before.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
      RAISE EXCEPTION 'Partner document cannot be approved until malware scan_status is clean (current: %).',
        v_before.scan_status
        USING ERRCODE = 'P0001';
    END IF;
    UPDATE public.partner_documents
       SET status           = 'approved'::public.verification_status,
           rejection_reason = NULL,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.partner_documents
       SET status           = 'rejected'::public.verification_status,
           rejection_reason = v_note,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSE
    UPDATE public.partner_documents
       SET status           = 'under_review'::public.verification_status,
           rejection_reason = v_note,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'PARTNER_DOC_REVIEW_' || upper(v_action), 'partner_documents', p_document_id::TEXT,
    jsonb_build_object('status', v_before.status, 'scan_status', v_before.scan_status),
    jsonb_build_object('status', v_after.status, 'scan_status', v_after.scan_status, 'note', v_note)
  )
  RETURNING id INTO v_audit_id;

  v_notif_idem := format('partner_doc_review:%s:%s:%s', v_after.id, v_action, v_audit_id);
  IF v_dp_uid IS NOT NULL THEN
    PERFORM public.emit_notification(
      v_dp_uid,
      'partner_doc_review_' || v_action,
      'partner_review',
      format('Partner document %s: %s', v_after.document_type, v_after.status),
      COALESCE(v_note, format('Document %s (v%s) is now %s.', v_after.document_type, v_after.version, v_after.status)),
      'partner_documents',
      v_after.id,
      '/',
      v_notif_idem,
      jsonb_build_object(
        'partner_id', v_after.partner_id,
        'document_id', v_after.id,
        'document_type', v_after.document_type,
        'status', v_after.status,
        'audit_id', v_audit_id
      )
    );
  END IF;

  v_response := jsonb_build_object(
    'ok', TRUE,
    'document_id', v_after.id,
    'partner_id', v_after.partner_id,
    'audit_id', v_audit_id,
    'document_type', v_after.document_type,
    'status', v_after.status,
    'scan_status', v_after.scan_status,
    'version', v_after.version
  );

  IF v_key IS NOT NULL THEN
    INSERT INTO public.review_request_idempotency (
      actor_user_id, operation_type, target_id, idempotency_key, payload_hash, response_json
    ) VALUES (
      v_actor, 'review_partner_document', p_document_id, v_key, v_payload_hash, v_response
    );
  END IF;

  RETURN v_response;
END;
$function$;
REVOKE ALL ON FUNCTION public.review_partner_document(UUID, TEXT, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_partner_document(UUID, TEXT, TEXT, TEXT) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. F36-P2-01 & F36-P2-02: Harden review_delivery_partner() (exact 5-arg sig)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.review_delivery_partner(
  p_partner_id      UUID,
  p_action          TEXT,
  p_note            TEXT DEFAULT NULL,
  p_home_hub_id     UUID DEFAULT NULL,
  p_idempotency_key TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_actor        UUID := (SELECT auth.uid());
  v_action       TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note         TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_key          TEXT := p_idempotency_key;
  v_payload_hash TEXT;
  v_existing     public.review_request_idempotency%ROWTYPE;
  v_before       public.delivery_partners%ROWTYPE;
  v_after        public.delivery_partners%ROWTYPE;
  v_hub_id       UUID;
  v_ptype        TEXT;
  v_missing      TEXT[] := ARRAY[]::TEXT[];
  v_req_types    TEXT[];
  v_rtype        TEXT;
  v_audit_id     UUID;
  v_notif_idem   TEXT;
  v_response     JSONB;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_platform_admin() OR public.is_ops_admin()) THEN
    RAISE EXCEPTION 'Only authorised PLAZ ops admins may review delivery partners.'
      USING ERRCODE = '42501';
  END IF;
  IF p_partner_id IS NULL THEN
    RAISE EXCEPTION 'Partner ID is required.' USING ERRCODE = '22004';
  END IF;
  IF v_action NOT IN ('approve', 'reject', 'more_info', 'suspend', 'reactivate') THEN
    RAISE EXCEPTION 'Invalid partner review action: %.', COALESCE(p_action, '<null>') USING ERRCODE = '22023';
  END IF;
  IF v_action IN ('reject', 'more_info', 'suspend') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action USING ERRCODE = '22023';
  END IF;

  IF p_idempotency_key IS NOT NULL THEN
    IF btrim(p_idempotency_key) = '' OR p_idempotency_key ~ '^[[:space:]]*$' THEN
      RAISE EXCEPTION 'Idempotency key must not be empty or whitespace-only.' USING ERRCODE = '22023';
    END IF;
    IF p_idempotency_key <> btrim(p_idempotency_key)
       OR p_idempotency_key ~ '^[[:space:]]|[[:space:]]$'
       OR p_idempotency_key ~ '[[:cntrl:]]' THEN
      RAISE EXCEPTION 'Idempotency key must not contain leading/trailing whitespace or control characters.' USING ERRCODE = '22023';
    END IF;
    IF length(p_idempotency_key) NOT BETWEEN 8 AND 128 THEN
      RAISE EXCEPTION 'Idempotency key must be between 8 and 128 characters.' USING ERRCODE = '22023';
    END IF;

    v_payload_hash := encode(
      extensions.digest(
        convert_to(v_action || '|' || COALESCE(v_note, '') || '|' || COALESCE(p_home_hub_id::TEXT, ''), 'UTF8'),
        'sha256'
      ),
      'hex'
    );
    PERFORM pg_advisory_xact_lock(
      hashtextextended(v_actor::TEXT || '|review_delivery_partner|' || p_partner_id::TEXT || '|' || v_key, 0)
    );
    SELECT * INTO v_existing
      FROM public.review_request_idempotency
     WHERE actor_user_id = v_actor
       AND operation_type = 'review_delivery_partner'
       AND target_id = p_partner_id
       AND idempotency_key = v_key;
    IF FOUND THEN
      IF v_existing.payload_hash <> v_payload_hash THEN
        RAISE EXCEPTION 'Idempotency key reuse with a different request payload is forbidden.' USING ERRCODE = '22023';
      END IF;
      RETURN v_existing.response_json || jsonb_build_object('replayed', TRUE);
    END IF;
  END IF;

  SELECT * INTO v_before FROM public.delivery_partners WHERE id = p_partner_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery partner not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_before.user_id IS NOT NULL AND v_before.user_id = v_actor THEN
    RAISE EXCEPTION 'Delivery partners cannot review or approve their own partner account.' USING ERRCODE = '42501';
  END IF;

  v_hub_id := COALESCE(p_home_hub_id, v_before.home_hub_id);
  IF p_home_hub_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.collection_hubs WHERE id = p_home_hub_id AND is_active = TRUE
  ) THEN
    RAISE EXCEPTION 'Assigned home hub not found or inactive.' USING ERRCODE = 'P0002';
  END IF;

  IF v_action = 'approve' THEN
    IF v_hub_id IS NULL THEN
      v_missing := array_append(v_missing, 'home_hub_id');
    END IF;
    v_ptype := COALESCE(v_before.partner_type, 'individual');
    IF v_ptype = 'individual' THEN
      v_req_types := ARRAY['identity_proof', 'driving_licence', 'vehicle_rc', 'address_proof'];
    ELSE
      v_req_types := ARRAY['business_registration', 'pan_proof', 'authorised_rep_id', 'vehicle_rc'];
    END IF;

    FOREACH v_rtype IN ARRAY v_req_types LOOP
      IF NOT EXISTS (
        SELECT 1 FROM public.partner_documents d
         WHERE d.partner_id = p_partner_id
           AND d.document_type = v_rtype
           AND d.status = 'approved'::public.verification_status
           AND d.scan_status = 'clean'::public.media_scan_status
      ) THEN
        v_missing := array_append(v_missing, 'approved_clean_' || v_rtype);
      END IF;
    END LOOP;

    IF array_length(v_missing, 1) IS NOT NULL THEN
      RAISE EXCEPTION 'Delivery partner approval blocked — missing mandatory KYC requirements: %.',
        array_to_string(v_missing, ', ')
        USING ERRCODE = 'P0001';
    END IF;
  END IF;

  IF v_action = 'reactivate' AND v_before.status <> 'suspended'::public.account_status THEN
    RAISE EXCEPTION 'Only suspended delivery partners can be reactivated (current: %). Use approve for KYC onboarding.',
      v_before.status
      USING ERRCODE = 'P0001';
  END IF;

  IF v_action IN ('approve', 'reactivate') THEN
    UPDATE public.delivery_partners
       SET status      = 'active'::public.account_status,
           home_hub_id = v_hub_id,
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
    UPDATE public.delivery_partners
       SET status       = 'suspended'::public.account_status,
           is_available = FALSE,
           review_note  = v_note,
           updated_at   = NOW()
     WHERE id = p_partner_id
    RETURNING * INTO v_after;
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor, 'PARTNER_REVIEW_' || upper(v_action), 'delivery_partners', p_partner_id::TEXT,
    jsonb_build_object('status', v_before.status, 'is_available', v_before.is_available, 'home_hub_id', v_before.home_hub_id),
    jsonb_build_object('status', v_after.status, 'is_available', v_after.is_available, 'home_hub_id', v_after.home_hub_id, 'review_note', v_note)
  )
  RETURNING id INTO v_audit_id;

  v_notif_idem := format('partner_review:%s:%s:%s', v_after.id, v_action, v_audit_id);
  PERFORM public.emit_notification(
    v_after.user_id,
    'partner_review_' || v_action,
    'partner_review',
    format('Delivery partner status: %s', v_after.status),
    CASE WHEN v_note IS NOT NULL
      THEN format('Your partner account (%s) was updated (%s). Note: %s', v_after.partner_code, v_action, v_note)
      ELSE format('Your partner account (%s) was updated (%s).', v_after.partner_code, v_action)
    END,
    'delivery_partners',
    v_after.id,
    '/',
    v_notif_idem,
    jsonb_build_object(
      'partner_id', v_after.id,
      'audit_id', v_audit_id,
      'action', v_action,
      'status', v_after.status
    )
  );

  v_response := jsonb_build_object(
    'ok', TRUE,
    'partner_id', v_after.id,
    'audit_id', v_audit_id,
    'action', v_action,
    'status', v_after.status,
    'is_available', v_after.is_available,
    'home_hub_id', v_after.home_hub_id,
    'review_note', v_after.review_note
  );

  IF v_key IS NOT NULL THEN
    INSERT INTO public.review_request_idempotency (
      actor_user_id, operation_type, target_id, idempotency_key, payload_hash, response_json
    ) VALUES (
      v_actor, 'review_delivery_partner', p_partner_id, v_key, v_payload_hash, v_response
    );
  END IF;

  RETURN v_response;
END;
$function$;
REVOKE ALL ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID, TEXT) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. F36-P2-03: Media column-guard triggers (lock scan_status / checksum for ALL
--    authenticated users including admins; unconditional clean-scan approval gate)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_seller_media_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_is_reviewer BOOLEAN := (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'::public.media_scan_status;
      NEW.sha256_checksum := NULL;
      IF NOT v_is_reviewer THEN
        NEW.review_status := 'pending';
        NEW.is_public_disclosable := FALSE;
        NEW.legal_restriction_status := 'none';
        NEW.reviewed_by := NULL;
        NEW.reviewed_at := NULL;
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status
         OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum THEN
        RAISE EXCEPTION 'scan_status and sha256_checksum can only be updated by the malware scanner service.' USING ERRCODE = '42501';
      END IF;
      IF NOT v_is_reviewer THEN
        IF NEW.review_status IS DISTINCT FROM OLD.review_status
           OR NEW.is_public_disclosable IS DISTINCT FROM OLD.is_public_disclosable
           OR NEW.storage_path IS DISTINCT FROM OLD.storage_path
           OR NEW.legal_restriction_status IS DISTINCT FROM OLD.legal_restriction_status THEN
          RAISE EXCEPTION 'Only authorised PLAZ reviewers may modify review, disclosure, integrity, or legal fields.' USING ERRCODE = '42501';
        END IF;
        IF OLD.review_status = 'approved' THEN
          RAISE EXCEPTION 'Approved seller_media cannot be overwritten; insert a new version with replaces_media_id.';
        END IF;
      END IF;
    END IF;
  END IF;

  IF (NEW.review_status = 'approved'::public.media_review_status OR NEW.is_public_disclosable = TRUE)
     AND (NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status
          OR NEW.legal_restriction_status IS DISTINCT FROM 'none'::public.legal_restriction_status) THEN
    RAISE EXCEPTION 'seller_media cannot be approved or marked disclosable until scan_status is clean and unrestricted.' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_seller_media_columns() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.guard_product_image_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_is_reviewer BOOLEAN := (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('verification_reviewer')
  );
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'::public.media_scan_status;
      NEW.sha256_checksum := NULL;
      IF NOT v_is_reviewer THEN
        NEW.review_status := 'pending';
        NEW.published_bucket := NULL;
        NEW.published_path := NULL;
        NEW.thumbnail_path := NULL;
        NEW.published_at := NULL;
        NEW.reviewed_by := NULL;
        NEW.reviewed_at := NULL;
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status
         OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum THEN
        RAISE EXCEPTION 'scan_status and sha256_checksum can only be updated by the malware scanner service.' USING ERRCODE = '42501';
      END IF;
      IF NOT v_is_reviewer THEN
        IF NEW.review_status IS DISTINCT FROM OLD.review_status
           OR NEW.published_bucket IS DISTINCT FROM OLD.published_bucket
           OR NEW.published_path IS DISTINCT FROM OLD.published_path
           OR NEW.thumbnail_path IS DISTINCT FROM OLD.thumbnail_path
           OR NEW.published_at IS DISTINCT FROM OLD.published_at THEN
          RAISE EXCEPTION 'Product image approval and promotion are restricted to authorised PLAZ reviewers/server.' USING ERRCODE = '42501';
        END IF;
        IF OLD.review_status = 'approved' AND NEW.staging_path IS DISTINCT FROM OLD.staging_path THEN
          RAISE EXCEPTION 'Approved product images cannot be overwritten; insert a new version with replaces_image_id.';
        END IF;
      END IF;
    END IF;
  END IF;

  IF (NEW.review_status = 'approved'::public.media_review_status OR NEW.published_path IS NOT NULL OR NEW.published_at IS NOT NULL)
     AND NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
    RAISE EXCEPTION 'Product image cannot be approved or published until scan_status is clean.' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_product_image_columns() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.guard_lab_report_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_is_reviewer BOOLEAN := (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  );
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'::public.media_scan_status;
      NEW.sha256_checksum := NULL;
      IF NOT v_is_reviewer THEN
        NEW.status := 'pending';
        NEW.legal_restriction_status := 'none';
        NEW.reviewed_by := NULL;
        NEW.reviewed_at := NULL;
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status
         OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum THEN
        RAISE EXCEPTION 'scan_status and sha256_checksum can only be updated by the malware scanner service.' USING ERRCODE = '42501';
      END IF;
      IF NOT v_is_reviewer THEN
        RAISE EXCEPTION 'Only authorised PLAZ reviewers may update lab_reports.' USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  IF NEW.status = 'approved'::public.verification_status
     AND NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
    RAISE EXCEPTION 'Lab report cannot be approved until scan_status is clean.' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_lab_report_columns() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.validate_order_evidence_integrity()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_ship_order UUID; v_assign_ship UUID; v_comp_order UUID;
BEGIN
  IF NEW.shipment_id IS NOT NULL THEN
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = NEW.shipment_id;
    IF NOT FOUND OR v_ship_order <> NEW.order_id THEN RAISE EXCEPTION 'shipment_id does not belong to order_id.'; END IF;
  END IF;
  IF NEW.assignment_id IS NOT NULL THEN
    SELECT shipment_id INTO v_assign_ship FROM public.delivery_assignments WHERE id = NEW.assignment_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'assignment_id not found.'; END IF;
    IF NEW.shipment_id IS NOT NULL AND v_assign_ship <> NEW.shipment_id THEN RAISE EXCEPTION 'assignment_id does not belong to shipment_id.'; END IF;
    SELECT order_id INTO v_ship_order FROM public.logistics_shipments WHERE id = v_assign_ship;
    IF v_ship_order <> NEW.order_id THEN RAISE EXCEPTION 'assignment_id does not belong to order_id.'; END IF;
  END IF;
  IF NEW.complaint_id IS NOT NULL THEN
    SELECT order_id INTO v_comp_order FROM public.complaints WHERE id = NEW.complaint_id;
    IF NOT FOUND OR (v_comp_order IS NOT NULL AND v_comp_order <> NEW.order_id) THEN RAISE EXCEPTION 'complaint_id does not match order_id.'; END IF;
  END IF;

  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'::public.media_scan_status;
      NEW.customer_visible := FALSE;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.scan_status IS DISTINCT FROM OLD.scan_status
         OR NEW.sha256_checksum IS DISTINCT FROM OLD.sha256_checksum THEN
        RAISE EXCEPTION 'scan_status and sha256_checksum can only be updated by the malware scanner service.' USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  IF NEW.customer_visible = TRUE
     AND (NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status
          OR NEW.legal_restriction_status IS DISTINCT FROM 'none'::public.legal_restriction_status) THEN
    RAISE EXCEPTION 'order_evidence cannot be customer_visible until scan_status is clean and unrestricted.' USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.validate_order_evidence_integrity() FROM PUBLIC, anon, authenticated;

-- -----------------------------------------------------------------------------
-- 5. F36-P2-03: NOT VALID clean-scan CHECK constraints
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_lab_reports_approved_clean') THEN
    ALTER TABLE public.lab_reports
      ADD CONSTRAINT chk_lab_reports_approved_clean
      CHECK (status <> 'approved'::public.verification_status OR scan_status = 'clean'::public.media_scan_status)
      NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_seller_media_approved_clean') THEN
    ALTER TABLE public.seller_media
      ADD CONSTRAINT chk_seller_media_approved_clean
      CHECK ((review_status <> 'approved'::public.media_review_status AND is_public_disclosable = FALSE)
             OR scan_status = 'clean'::public.media_scan_status)
      NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_product_images_approved_clean') THEN
    ALTER TABLE public.product_images
      ADD CONSTRAINT chk_product_images_approved_clean
      CHECK ((review_status <> 'approved'::public.media_review_status AND published_path IS NULL AND published_at IS NULL)
             OR scan_status = 'clean'::public.media_scan_status)
      NOT VALID;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_order_evidence_visible_clean') THEN
    ALTER TABLE public.order_evidence
      ADD CONSTRAINT chk_order_evidence_visible_clean
      CHECK (customer_visible = FALSE OR (scan_status = 'clean'::public.media_scan_status
             AND legal_restriction_status = 'none'::public.legal_restriction_status))
      NOT VALID;
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 6. F36-P2-03: Direct Storage SELECT RLS clean-scan enforcement
--    (preserves pending-partner own-doc read on clean docs, ops_manager scoping,
--     private_legal exclusion, and /originals/inspections/ operational read)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS storage_prod_staging_read ON storage.objects;
CREATE POLICY storage_prod_staging_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'product-media-staging'
    AND EXISTS (
      SELECT 1 FROM public.product_images pi
       WHERE pi.staging_bucket = 'product-media-staging'
         AND pi.staging_path = storage.objects.name
         AND pi.scan_status = 'clean'::public.media_scan_status
         AND pi.legal_restriction_status = 'none'::public.legal_restriction_status
         AND pi.storage_object_erased_at IS NULL
    )
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
    )
  );

DROP POLICY IF EXISTS storage_seller_media_read ON storage.objects;
CREATE POLICY storage_seller_media_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'seller-media'
    AND EXISTS (
      SELECT 1 FROM public.seller_media sm
       WHERE sm.bucket_name = 'seller-media'
         AND sm.storage_path = storage.objects.name
         AND sm.scan_status = 'clean'::public.media_scan_status
         AND sm.legal_restriction_status = 'none'::public.legal_restriction_status
         AND sm.storage_object_erased_at IS NULL
    )
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
      OR public.has_role('ops_manager')
    )
  );

DROP POLICY IF EXISTS storage_identity_restricted_read ON storage.objects;
CREATE POLICY storage_identity_restricted_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'identity-documents'
    AND EXISTS (
      SELECT 1 FROM public.seller_documents sd
       WHERE sd.bucket_name = 'identity-documents'
         AND sd.storage_path = storage.objects.name
         AND sd.document_scope = 'identity'
         AND sd.scan_status = 'clean'::public.media_scan_status
         AND sd.legal_restriction_status = 'none'::public.legal_restriction_status
         AND sd.storage_object_erased_at IS NULL
    )
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')
    )
  );

DROP POLICY IF EXISTS storage_verif_originals_read ON storage.objects;
CREATE POLICY storage_verif_originals_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (
      (
        (storage.foldername(name))[3] = 'seller_docs'
        AND (
          EXISTS (
            SELECT 1 FROM public.seller_documents sd
             WHERE sd.bucket_name = 'verification-documents'
               AND sd.storage_path = storage.objects.name
               AND sd.scan_status = 'clean'::public.media_scan_status
               AND sd.legal_restriction_status = 'none'::public.legal_restriction_status
               AND sd.storage_object_erased_at IS NULL
               AND (
                 (storage.foldername(storage.objects.name))[1] = public.current_seller_id()::TEXT
                 OR public.has_role('super_admin') OR public.has_role('admin')
                 OR ((public.has_role('quality_inspector') OR public.has_role('verification_reviewer'))
                     AND sd.document_scope <> 'private_legal')
               )
          )
          OR EXISTS (
            SELECT 1 FROM public.lab_reports lr
             WHERE lr.bucket_name = 'verification-documents'
               AND lr.storage_path = storage.objects.name
               AND lr.scan_status = 'clean'::public.media_scan_status
               AND lr.legal_restriction_status = 'none'::public.legal_restriction_status
               AND lr.storage_object_erased_at IS NULL
               AND (
                 (storage.foldername(storage.objects.name))[1] = public.current_seller_id()::TEXT
                 OR public.has_role('super_admin') OR public.has_role('admin')
                 OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
               )
          )
        )
      )
      OR (
        (storage.foldername(name))[3] = 'partner_docs'
        AND EXISTS (
          SELECT 1 FROM public.partner_documents pd
           WHERE pd.bucket_name = 'verification-documents'
             AND pd.storage_path = storage.objects.name
             AND pd.scan_status = 'clean'::public.media_scan_status
        )
        AND (
          EXISTS (
            SELECT 1 FROM public.delivery_partners dp
             WHERE dp.user_id = (SELECT auth.uid())
               AND (storage.foldername(storage.objects.name))[1] = dp.id::TEXT
          )
          OR public.has_role('ops_manager'::public.plaz_role)
          OR public.has_role('super_admin'::public.plaz_role)
          OR public.has_role('admin'::public.plaz_role)
          OR public.has_role('quality_inspector'::public.plaz_role)
          OR public.has_role('verification_reviewer'::public.plaz_role)
        )
      )
      OR (
        (storage.foldername(name))[3] = 'inspections'
        AND EXISTS (
          SELECT 1 FROM public.quality_inspections qi
           WHERE qi.legal_restriction_status = 'none'::public.legal_restriction_status
             AND qi.storage_object_erased_at IS NULL
             AND storage.objects.name = ANY(qi.evidence_paths)
        )
        AND (
          (storage.foldername(name))[1] = public.current_seller_id()::TEXT
          OR public.has_role('super_admin'::public.plaz_role)
          OR public.has_role('admin'::public.plaz_role)
          OR public.has_role('quality_inspector'::public.plaz_role)
          OR public.has_role('verification_reviewer'::public.plaz_role)
        )
      )
    )
  );

COMMIT;

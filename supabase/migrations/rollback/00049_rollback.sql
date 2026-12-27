-- =============================================================================
-- Rollback for Migration 00049: Partner KYC Storage RLS & Notification Hardening
-- Restores exact pre-00049 Storage policies AND exact migration 00044 RPC
-- definitions for review_partner_document() and review_delivery_partner().
-- Does NOT delete any notification rows or audit_logs.
-- =============================================================================

-- 1. Restore storage_verif_originals_read
DROP POLICY IF EXISTS storage_verif_originals_read ON storage.objects;

CREATE POLICY storage_verif_originals_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (
      (storage.foldername(name))[1] = (public.current_seller_id())::text
      OR public.has_role('super_admin'::public.plaz_role)
      OR public.has_role('admin'::public.plaz_role)
      OR public.has_role('quality_inspector'::public.plaz_role)
      OR public.has_role('verification_reviewer'::public.plaz_role)
    )
  );

-- 2. Restore storage_partner_docs_upload
DROP POLICY IF EXISTS storage_partner_docs_upload ON storage.objects;

CREATE POLICY storage_partner_docs_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-fA-F-]+/originals/partner_docs/[0-9a-fA-F-]+\.(jpg|jpeg|png|webp|pdf)$'
    AND EXISTS (
      SELECT 1
      FROM public.delivery_partners dp
      WHERE dp.user_id = (SELECT auth.uid())
        AND split_part(objects.name, '/', 1) = dp.id::text
    )
  );

-- 3. Restore review_partner_document() to exact migration 00044 definition
CREATE OR REPLACE FUNCTION public.review_partner_document(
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
  v_actor  UUID := (SELECT auth.uid());
  v_action TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note   TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_before public.partner_documents%ROWTYPE;
  v_after  public.partner_documents%ROWTYPE;
  v_dp_uid UUID;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_platform_admin() OR public.is_ops_admin() OR public.is_verification_staff()) THEN
    RAISE EXCEPTION 'Only authorised PLAZ reviewers may review partner documents.' USING ERRCODE = '42501';
  END IF;
  IF v_action NOT IN ('approve', 'reject', 'more_info') THEN
    RAISE EXCEPTION 'Invalid document review action: %.', COALESCE(p_action, '<null>') USING ERRCODE = '22023';
  END IF;
  IF v_action IN ('reject', 'more_info') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_before FROM public.partner_documents WHERE id = p_document_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Partner document not found.' USING ERRCODE = 'P0002';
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

  SELECT user_id INTO v_dp_uid FROM public.delivery_partners WHERE id = v_after.partner_id;
  IF v_dp_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_dp_uid, 'in_app',
      format('Partner document %s: %s', v_after.document_type, v_after.status),
      COALESCE(v_note, format('Document %s (v%s) is now %s.', v_after.document_type, v_after.version, v_after.status)),
      jsonb_build_object('partner_id', v_after.partner_id, 'document_id', v_after.id, 'document_type', v_after.document_type, 'status', v_after.status)
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'PARTNER_DOC_REVIEW_' || upper(v_action), 'partner_documents', p_document_id::TEXT,
    jsonb_build_object('status', v_before.status, 'scan_status', v_before.scan_status),
    jsonb_build_object('status', v_after.status, 'scan_status', v_after.scan_status, 'note', v_note)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'document_id', v_after.id,
    'partner_id', v_after.partner_id,
    'document_type', v_after.document_type,
    'status', v_after.status,
    'scan_status', v_after.scan_status,
    'version', v_after.version
  );
END;
$$;
REVOKE ALL ON FUNCTION public.review_partner_document(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_partner_document(UUID, TEXT, TEXT) TO authenticated;

-- 4. Restore review_delivery_partner() to exact migration 00044 definition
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
  v_actor      UUID := (SELECT auth.uid());
  v_action     TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note       TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_before     public.delivery_partners%ROWTYPE;
  v_after      public.delivery_partners%ROWTYPE;
  v_hub_id     UUID;
  v_ptype      TEXT;
  v_missing    TEXT[] := ARRAY[]::TEXT[];
  v_req_types  TEXT[];
  v_rtype      TEXT;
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

  SELECT * INTO v_before FROM public.delivery_partners WHERE id = p_partner_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Delivery partner not found.' USING ERRCODE = 'P0002';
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

-- =============================================================================
-- PLAZ Migration 00047: P1 Workflow Completion & Integration (F12.15)
-- Local implementation ONLY — NOT applied to Staging or Production.
--
-- Remediates F12.13 / F12.15 findings:
--   1. F12.15-B (P1-07): Allow authorised sellers (public.seller_has_order) to
--      read order_revisions for orders they fulfil. Unrelated sellers denied.
--   2. F12.15-C: Atomic SECURITY DEFINER RPC review_seller_document() with
--      role gate, self-approval block, clean malware-scan gate, audit_logs,
--      and seller notification.
--   3. F12.15-A (P1-06): Atomic SECURITY DEFINER RPC register_seller_application()
--      forcing status='pending', preventing duplicate seller rows, and assigning
--      ONLY the 'seller' role in user_roles (never privileged roles).
--
-- Zero changes to migrations 00001–00046.
-- =============================================================================

BEGIN;

-- 1. F12.15-B: Allow authorised sellers to read order_revisions for their orders
DROP POLICY IF EXISTS order_revisions_read ON public.order_revisions;
CREATE POLICY order_revisions_read ON public.order_revisions
  FOR SELECT
  TO authenticated
  USING (
    public.customer_owns_order(order_id)
    OR public.seller_has_order(order_id)
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent'::public.plaz_role)
  );

-- 2. F12.15-C: Atomic audited RPC for reviewing seller KYC/compliance documents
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

  SELECT * INTO v_before
    FROM public.seller_documents
   WHERE id = p_document_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Seller document not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT user_id INTO v_seller_uid
    FROM public.sellers
   WHERE id = v_before.seller_id;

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
       SET status           = 'approved'::public.verification_status,
           rejection_reason = NULL,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.seller_documents
       SET status           = 'rejected'::public.verification_status,
           rejection_reason = v_note,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  ELSE
    UPDATE public.seller_documents
       SET status           = 'under_review'::public.verification_status,
           rejection_reason = v_note,
           reviewed_by      = v_actor,
           reviewed_at      = NOW()
     WHERE id = p_document_id
    RETURNING * INTO v_after;
  END IF;

  IF v_seller_uid IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_seller_uid,
      'in_app',
      format('Seller document %s: %s', v_after.document_type, v_after.status),
      COALESCE(v_note, format('Document %s (v%s) is now %s.', v_after.document_type, v_after.version, v_after.status)),
      jsonb_build_object(
        'category', 'seller_review',
        'event_type', 'seller_document.reviewed',
        'deep_link', '/seller/kyc',
        'seller_id', v_after.seller_id,
        'document_id', v_after.id,
        'document_type', v_after.document_type,
        'status', v_after.status
      )
    );
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor,
    'SELLER_DOC_REVIEW_' || upper(v_action),
    'seller_documents',
    p_document_id::TEXT,
    jsonb_build_object('status', v_before.status, 'scan_status', v_before.scan_status),
    jsonb_build_object('status', v_after.status, 'scan_status', v_after.scan_status, 'note', v_note)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'document_id', v_after.id,
    'seller_id', v_after.seller_id,
    'document_type', v_after.document_type,
    'status', v_after.status,
    'scan_status', v_after.scan_status,
    'version', v_after.version
  );
END;
$$;
REVOKE ALL ON FUNCTION public.review_seller_document(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_seller_document(UUID, TEXT, TEXT) TO authenticated;

-- 3. F12.15-A: Atomic seller onboarding RPC (always pending, assigns ONLY 'seller' role)
CREATE OR REPLACE FUNCTION public.register_seller_application(
  p_business_name        TEXT,
  p_legal_entity_name    TEXT DEFAULT NULL,
  p_legal_entity_type    TEXT DEFAULT NULL,
  p_business_email       TEXT DEFAULT NULL,
  p_business_phone       TEXT DEFAULT NULL,
  p_address_line_1       TEXT DEFAULT NULL,
  p_city                 TEXT DEFAULT NULL,
  p_state                TEXT DEFAULT NULL,
  p_postal_code          TEXT DEFAULT NULL,
  p_pickup_address_line_1 TEXT DEFAULT NULL,
  p_pickup_city          TEXT DEFAULT NULL,
  p_pickup_state         TEXT DEFAULT NULL,
  p_pickup_postal_code   TEXT DEFAULT NULL,
  p_pan_masked           TEXT DEFAULT NULL,
  p_fssai_license_number TEXT DEFAULT NULL,
  p_gstin                TEXT DEFAULT NULL,
  p_payout_account_last4 TEXT DEFAULT NULL,
  p_payout_ifsc          TEXT DEFAULT NULL,
  p_agreement_version    TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor  UUID := (SELECT auth.uid());
  v_slug   TEXT;
  v_seller public.sellers%ROWTYPE;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  IF length(btrim(COALESCE(p_business_name, ''))) < 2 THEN
    RAISE EXCEPTION 'Business name is required.' USING ERRCODE = '22023';
  END IF;

  IF length(btrim(COALESCE(p_business_email, ''))) < 5 OR position('@' IN p_business_email) = 0 THEN
    RAISE EXCEPTION 'Valid business email is required.' USING ERRCODE = '22023';
  END IF;

  IF length(btrim(COALESCE(p_business_phone, ''))) < 8 THEN
    RAISE EXCEPTION 'Valid business phone is required.' USING ERRCODE = '22023';
  END IF;

  IF length(btrim(COALESCE(p_city, ''))) < 2 OR length(btrim(COALESCE(p_state, ''))) < 2 THEN
    RAISE EXCEPTION 'City and state are required.' USING ERRCODE = '22023';
  END IF;

  IF COALESCE(btrim(p_postal_code), '') !~ '^\d{6}$' THEN
    RAISE EXCEPTION 'A valid 6-digit postal code is required.' USING ERRCODE = '22023';
  END IF;

  IF length(btrim(COALESCE(p_agreement_version, ''))) < 2 THEN
    RAISE EXCEPTION 'Seller agreement acceptance is required.' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (SELECT 1 FROM public.sellers WHERE user_id = v_actor) THEN
    RAISE EXCEPTION 'A seller application already exists for this user.' USING ERRCODE = '23505';
  END IF;

  v_slug := lower(regexp_replace(btrim(p_business_name), '[^a-zA-Z0-9]+', '-', 'g'))
    || '-' || substring(replace(gen_random_uuid()::TEXT, '-', ''), 1, 6);

  INSERT INTO public.sellers (
    user_id, business_name, legal_entity_name, legal_entity_type, slug,
    business_email, business_phone, address_line_1, city, state, postal_code,
    pickup_address_line_1, pickup_city, pickup_state, pickup_postal_code,
    pan_masked, fssai_license_number, gstin, payout_account_last4, payout_ifsc,
    agreement_accepted_at, agreement_version, status
  ) VALUES (
    v_actor,
    btrim(p_business_name),
    NULLIF(btrim(COALESCE(p_legal_entity_name, '')), ''),
    NULLIF(btrim(COALESCE(p_legal_entity_type, '')), ''),
    v_slug,
    btrim(p_business_email),
    btrim(p_business_phone),
    COALESCE(NULLIF(btrim(COALESCE(p_address_line_1, '')), ''), btrim(p_city)),
    btrim(p_city),
    btrim(p_state),
    btrim(p_postal_code),
    COALESCE(NULLIF(btrim(COALESCE(p_pickup_address_line_1, '')), ''), NULLIF(btrim(COALESCE(p_address_line_1, '')), '')),
    COALESCE(NULLIF(btrim(COALESCE(p_pickup_city, '')), ''), btrim(p_city)),
    COALESCE(NULLIF(btrim(COALESCE(p_pickup_state, '')), ''), btrim(p_state)),
    COALESCE(NULLIF(btrim(COALESCE(p_pickup_postal_code, '')), ''), btrim(p_postal_code)),
    NULLIF(btrim(COALESCE(p_pan_masked, '')), ''),
    NULLIF(btrim(COALESCE(p_fssai_license_number, '')), ''),
    NULLIF(upper(btrim(COALESCE(p_gstin, ''))), ''),
    NULLIF(btrim(COALESCE(p_payout_account_last4, '')), ''),
    NULLIF(upper(btrim(COALESCE(p_payout_ifsc, ''))), ''),
    NOW(),
    btrim(p_agreement_version),
    'pending'::public.account_status
  ) RETURNING * INTO v_seller;

  -- Assign ONLY the least-privilege 'seller' role (never any admin/privileged role)
  INSERT INTO public.user_roles (user_id, role)
  VALUES (v_actor, 'seller'::public.plaz_role)
  ON CONFLICT (user_id, role) DO NOTHING;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    v_actor,
    'SELLER_REGISTERED',
    'sellers',
    v_seller.id::TEXT,
    jsonb_build_object(
      'business_name', v_seller.business_name,
      'slug', v_seller.slug,
      'status', v_seller.status,
      'agreement_version', v_seller.agreement_version
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'seller_id', v_seller.id,
    'slug', v_seller.slug,
    'status', v_seller.status
  );
END;
$$;
REVOKE ALL ON FUNCTION public.register_seller_application(
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT
) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.register_seller_application(
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT
) TO authenticated;

COMMIT;

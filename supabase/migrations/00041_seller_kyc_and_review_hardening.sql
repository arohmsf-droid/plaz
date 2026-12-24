-- =============================================================================
-- PLAZ Migration 00041: Seller KYC DB Gate, Atomic Review & Onboarding (F12.2)
-- Local implementation ONLY — NOT applied to Staging or Production.
--
-- Controls:
--   1. Hardens public.guard_seller_document_columns() + adds NOT VALID CHECK
--      chk_seller_documents_approved_clean so NO path (UI, PostgREST, SQL,
--      or service_role) can set seller_documents.status = 'approved' unless
--      scan_status = 'clean'.
--   2. Adds nullable onboarding columns on public.sellers (legal_entity_type,
--      pan_masked, pickup_*, agreement_*, review_note) — 100% backwards
--      compatible; never stores plaintext full PAN or bank account number.
--   3. Creates atomic public.review_seller(p_seller_id, p_action, p_note) RPC
--      mirroring public.review_product() (00028) with strict role checks,
--      row locking, consistent status/lifecycle updates, and audit_logs.
--   4. Aligns storage.buckets 'product-media-staging' file_size_limit to 3 MB
--      (3145728 bytes) to match media-validate-upload.
-- =============================================================================

BEGIN;

-- 1. Enforce scan_status = 'clean' before seller_documents approval at DB level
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
  -- Enforce evidence lineage server-side on INSERT (prevents cross-seller refs & version spoofing)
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

  -- Authenticated users (including admins/reviewers) cannot spoof malware scan results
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

  -- Absolute fail-closed malware gate (applies to admins, reviewers, API, and SQL)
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

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'seller_documents'
      AND c.conname = 'chk_seller_documents_approved_clean'
  ) THEN
    ALTER TABLE public.seller_documents
      ADD CONSTRAINT chk_seller_documents_approved_clean CHECK (
        status <> 'approved'::public.verification_status
        OR scan_status = 'clean'::public.media_scan_status
      ) NOT VALID;
  END IF;
END;
$$;

-- 2. Additive seller onboarding fields (nullable, masked PAN only)
ALTER TABLE public.sellers
  ADD COLUMN IF NOT EXISTS legal_entity_type TEXT
    CHECK (legal_entity_type IS NULL OR legal_entity_type IN (
      'individual', 'sole_proprietorship', 'partnership', 'llp',
      'private_limited', 'fpo_cooperative', 'other'
    )),
  ADD COLUMN IF NOT EXISTS pan_masked TEXT,
  ADD COLUMN IF NOT EXISTS pickup_address_line_1 TEXT,
  ADD COLUMN IF NOT EXISTS pickup_city TEXT,
  ADD COLUMN IF NOT EXISTS pickup_state TEXT,
  ADD COLUMN IF NOT EXISTS pickup_postal_code TEXT
    CHECK (pickup_postal_code IS NULL OR pickup_postal_code ~ '^\d{6}$'),
  ADD COLUMN IF NOT EXISTS agreement_accepted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS agreement_version TEXT,
  ADD COLUMN IF NOT EXISTS review_note TEXT;

-- 3. Atomic Seller Review RPC (mirrors review_product from 00028)
CREATE OR REPLACE FUNCTION public.review_seller(
  p_seller_id UUID,
  p_action    TEXT,
  p_note      TEXT DEFAULT NULL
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
  v_before public.sellers%ROWTYPE;
  v_after  public.sellers%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT (
    public.is_platform_admin() OR public.is_ops_admin() OR public.is_verification_staff()
  ) THEN
    RAISE EXCEPTION 'Only authorised PLAZ administrators or verification staff may review sellers.'
      USING ERRCODE = '42501';
  END IF;

  IF p_seller_id IS NULL THEN
    RAISE EXCEPTION 'Seller ID is required.' USING ERRCODE = '22004';
  END IF;

  IF v_action NOT IN ('approve', 'reject', 'more_info', 'suspend') THEN
    RAISE EXCEPTION 'Invalid seller review action: %. Allowed: approve, reject, more_info, suspend.',
      COALESCE(p_action, '<null>')
      USING ERRCODE = '22023';
  END IF;

  IF v_action IN ('reject', 'more_info', 'suspend') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_before
    FROM public.sellers
   WHERE id = p_seller_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Seller not found.' USING ERRCODE = 'P0002';
  END IF;

  IF v_action = 'approve' THEN
    -- Mandatory KYC & agreement gate before seller approval
    DECLARE
      v_missing TEXT[] := ARRAY[]::TEXT[];
    BEGIN
      IF v_before.agreement_accepted_at IS NULL OR v_before.agreement_version IS NULL THEN
        v_missing := array_append(v_missing, 'seller_agreement_acceptance');
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.seller_documents d
         WHERE d.seller_id = p_seller_id
           AND d.document_scope = 'identity'
           AND d.document_type IN ('pan', 'id_proof')
           AND d.status = 'approved'::public.verification_status
           AND d.scan_status = 'clean'::public.media_scan_status
      ) THEN
        v_missing := array_append(v_missing, 'approved_clean_identity_document (pan or id_proof)');
      END IF;
      IF NOT EXISTS (
        SELECT 1 FROM public.seller_documents d
         WHERE d.seller_id = p_seller_id
           AND d.document_type = 'fssai_license'
           AND d.status = 'approved'::public.verification_status
           AND d.scan_status = 'clean'::public.media_scan_status
      ) THEN
        v_missing := array_append(v_missing, 'approved_clean_fssai_license');
      END IF;
      IF v_before.gstin IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.seller_documents d
         WHERE d.seller_id = p_seller_id
           AND d.document_type = 'gst_certificate'
           AND d.status = 'approved'::public.verification_status
           AND d.scan_status = 'clean'::public.media_scan_status
      ) THEN
        v_missing := array_append(v_missing, 'approved_clean_gst_certificate');
      END IF;

      IF array_length(v_missing, 1) IS NOT NULL THEN
        RAISE EXCEPTION 'Seller approval blocked — missing mandatory verification requirements: %.',
          array_to_string(v_missing, ', ')
          USING ERRCODE = 'P0001';
      END IF;
    END;

    UPDATE public.sellers
       SET status           = 'active'::public.account_status,
           lifecycle_status = 'approved'::public.seller_lifecycle_status,
           approved_by      = v_actor,
           approved_at      = NOW(),
           review_note      = v_note
     WHERE id = p_seller_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.sellers
       SET status           = 'rejected'::public.account_status,
           lifecycle_status = 'rejected'::public.seller_lifecycle_status,
           approved_by      = NULL,
           approved_at      = NULL,
           review_note      = v_note
     WHERE id = p_seller_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'more_info' THEN
    UPDATE public.sellers
       SET status           = 'pending'::public.account_status,
           lifecycle_status = 'more_info_required'::public.seller_lifecycle_status,
           approved_by      = NULL,
           approved_at      = NULL,
           review_note      = v_note
     WHERE id = p_seller_id
    RETURNING * INTO v_after;
  ELSE
    -- suspend
    UPDATE public.sellers
       SET status           = 'suspended'::public.account_status,
           lifecycle_status = 'suspended'::public.seller_lifecycle_status,
           review_note      = v_note
     WHERE id = p_seller_id
    RETURNING * INTO v_after;
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id,
    action,
    entity_table,
    entity_id,
    before_state,
    after_state
  ) VALUES (
    v_actor,
    'SELLER_REVIEW_' || upper(v_action),
    'sellers',
    p_seller_id::TEXT,
    jsonb_build_object(
      'status',           v_before.status,
      'lifecycle_status', v_before.lifecycle_status,
      'approved_by',      v_before.approved_by,
      'approved_at',      v_before.approved_at,
      'review_note',      v_before.review_note
    ),
    jsonb_build_object(
      'status',           v_after.status,
      'lifecycle_status', v_after.lifecycle_status,
      'approved_by',      v_after.approved_by,
      'approved_at',      v_after.approved_at,
      'review_note',      v_after.review_note
    )
  );

  RETURN jsonb_build_object(
    'ok',               TRUE,
    'seller_id',        v_after.id,
    'action',           v_action,
    'status',           v_after.status,
    'lifecycle_status', v_after.lifecycle_status,
    'approved_by',      v_after.approved_by,
    'approved_at',      v_after.approved_at,
    'review_note',      v_after.review_note
  );
END;
$$;
REVOKE ALL ON FUNCTION public.review_seller(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_seller(UUID, TEXT, TEXT) TO authenticated;

-- 4. Align product-media-staging bucket limit with media-validate-upload (3 MB)
UPDATE storage.buckets
   SET file_size_limit = 3145728
 WHERE id = 'product-media-staging';

DO $$
BEGIN
  IF to_regprocedure('public.review_seller(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00041]: review_seller RPC missing.';
  END IF;
  RAISE NOTICE 'PASS [00041]: seller KYC clean-scan gate, review_seller RPC, onboarding fields, and 3 MB bucket limit applied.';
END;
$$;

COMMIT;

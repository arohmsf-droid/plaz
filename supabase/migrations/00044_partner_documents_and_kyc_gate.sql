-- =============================================================================
-- PLAZ Migration 00044: Partner Registration, KYC Documents & Approval Gate
-- Phase: F12.4A — Local implementation ONLY (NOT applied to Staging/Prod)
--
-- Reuses existing verification-documents private bucket, ClamAV scanner,
-- media-validate-upload / media-signed-url Edge Functions, and F12.4
-- delivery_partners / review_delivery_partner() / partner_set_availability().
-- Zero changes to migrations 00001–00043.
-- =============================================================================

BEGIN;

-- 1. Partner KYC documents table (mirrors seller_documents security model)
CREATE TABLE IF NOT EXISTS public.partner_documents (
  id                     UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  partner_id             UUID NOT NULL REFERENCES public.delivery_partners(id) ON DELETE CASCADE,
  bucket_name            TEXT NOT NULL DEFAULT 'verification-documents'
                           CHECK (bucket_name = 'verification-documents'),
  document_scope         TEXT NOT NULL
                           CHECK (document_scope IN ('identity', 'vehicle', 'business', 'address', 'profile')),
  document_type          TEXT NOT NULL
                           CHECK (document_type IN (
                             'identity_proof', 'driving_licence', 'vehicle_rc',
                             'vehicle_insurance', 'address_proof', 'profile_photo',
                             'business_registration', 'pan_proof', 'gst_certificate',
                             'authorised_rep_id', 'business_address_proof'
                           )),
  document_number_masked TEXT,
  storage_path           TEXT NOT NULL UNIQUE,
  mime_type              TEXT NOT NULL CHECK (mime_type IN ('application/pdf', 'image/jpeg', 'image/png', 'image/webp')),
  file_size_bytes        INTEGER NOT NULL CHECK (file_size_bytes > 0 AND file_size_bytes <= 15728640),
  sha256_checksum        TEXT,
  scan_status            public.media_scan_status NOT NULL DEFAULT 'pending',
  status                 public.verification_status NOT NULL DEFAULT 'pending',
  rejection_reason       TEXT,
  replaces_document_id   UUID REFERENCES public.partner_documents(id) ON DELETE RESTRICT,
  version                INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
  reviewed_by            UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_at            TIMESTAMPTZ,
  created_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at             TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT chk_partner_documents_approved_clean CHECK (
    status <> 'approved'::public.verification_status
    OR scan_status = 'clean'::public.media_scan_status
  )
);

CREATE INDEX IF NOT EXISTS idx_partner_documents_partner
  ON public.partner_documents (partner_id, document_type, version DESC);

CREATE INDEX IF NOT EXISTS idx_partner_documents_scan
  ON public.partner_documents (scan_status, status);

-- 2. Strict RLS on partner_documents (uses user_id = auth.uid() so pending partners can manage own KYC)
ALTER TABLE public.partner_documents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.partner_documents FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE ON TABLE public.partner_documents TO authenticated;

DROP POLICY IF EXISTS partner_documents_read ON public.partner_documents;
CREATE POLICY partner_documents_read ON public.partner_documents
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.delivery_partners dp
       WHERE dp.id = partner_documents.partner_id
         AND dp.user_id = (SELECT auth.uid())
    )
    OR public.is_platform_admin()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  );

DROP POLICY IF EXISTS partner_documents_insert ON public.partner_documents;
CREATE POLICY partner_documents_insert ON public.partner_documents
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.delivery_partners dp
       WHERE dp.id = partner_documents.partner_id
         AND dp.user_id = (SELECT auth.uid())
    )
  );

DROP POLICY IF EXISTS partner_documents_admin_update ON public.partner_documents;
CREATE POLICY partner_documents_admin_update ON public.partner_documents
  FOR UPDATE TO authenticated
  USING (
    public.is_platform_admin()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  )
  WITH CHECK (
    public.is_platform_admin()
    OR public.is_ops_admin()
    OR public.is_verification_staff()
  );

-- 3. Trigger: path ownership, immutable lineage, and service-role-only scan_status
CREATE OR REPLACE FUNCTION public.guard_partner_document_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_prev_partner UUID;
  v_prev_version INT;
  v_expected_pfx TEXT := NEW.partner_id::TEXT || '/originals/partner_docs/';
BEGIN
  IF NEW.storage_path NOT LIKE v_expected_pfx || '%'
     OR NEW.storage_path LIKE '%..%'
     OR NEW.storage_path LIKE '%\%' THEN
    RAISE EXCEPTION 'Partner document must use path verification-documents/<partner_id>/originals/partner_docs/<doc_id>.<ext>.'
      USING ERRCODE = '22023';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.replaces_document_id IS NULL THEN
      NEW.version := 1;
    ELSE
      SELECT partner_id, version
        INTO v_prev_partner, v_prev_version
        FROM public.partner_documents
       WHERE id = NEW.replaces_document_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Referenced replaces_document_id does not exist.' USING ERRCODE = 'P0002';
      END IF;
      IF v_prev_partner <> NEW.partner_id THEN
        RAISE EXCEPTION 'Cross-partner document replacement is forbidden.' USING ERRCODE = '42501';
      END IF;
      NEW.version := v_prev_version + 1;
    END IF;
  END IF;

  -- Authenticated users (including admins/reviewers) cannot spoof malware scan results
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      NEW.scan_status := 'pending'::public.media_scan_status;
      NEW.status := 'pending'::public.verification_status;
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
         OR NEW.version IS DISTINCT FROM OLD.version
         OR NEW.partner_id IS DISTINCT FROM OLD.partner_id
         OR NEW.storage_path IS DISTINCT FROM OLD.storage_path THEN
        RAISE EXCEPTION 'Partner document lineage and storage path are immutable.'
          USING ERRCODE = '42501';
      END IF;
      IF NOT (public.is_platform_admin() OR public.is_ops_admin() OR public.is_verification_staff()) THEN
        RAISE EXCEPTION 'Only authorised PLAZ reviewers may update partner_documents.'
          USING ERRCODE = '42501';
      END IF;
    END IF;
  END IF;

  -- Fail-closed clean-scan gate for ALL paths
  IF NEW.status = 'approved'::public.verification_status
     AND NEW.scan_status IS DISTINCT FROM 'clean'::public.media_scan_status THEN
    RAISE EXCEPTION 'Partner document cannot be approved until malware scan_status is clean (current: %).',
      COALESCE(NEW.scan_status::TEXT, 'null')
      USING ERRCODE = 'P0001';
  END IF;

  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_partner_document_columns() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_partner_documents_guard ON public.partner_documents;
CREATE TRIGGER trg_partner_documents_guard
  BEFORE INSERT OR UPDATE ON public.partner_documents
  FOR EACH ROW EXECUTE FUNCTION public.guard_partner_document_columns();

-- 4. Storage upload policy for own partner folder in private verification-documents
DROP POLICY IF EXISTS storage_partner_docs_upload ON storage.objects;
CREATE POLICY storage_partner_docs_upload ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-fA-F-]+/originals/partner_docs/[0-9a-fA-F-]+\.(jpg|jpeg|png|webp|pdf)$'
    AND EXISTS (
      SELECT 1 FROM public.delivery_partners dp
       WHERE dp.user_id = (SELECT auth.uid())
         AND split_part(name, '/', 1) = dp.id::TEXT
    )
  );

-- 5. Atomic Partner Self-Registration RPC (always pending + offline)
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

-- 6. Atomic Admin Partner Document Review RPC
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

-- 7. Upgrade review_delivery_partner(): enforce mandatory KYC + clean scan + home hub on approve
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

DO $$
BEGIN
  IF to_regclass('public.partner_documents') IS NULL
     OR to_regprocedure('public.register_delivery_partner(text,text,text,boolean,numeric,text,text,text,text[],uuid)') IS NULL
     OR to_regprocedure('public.review_partner_document(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00044]: one or more partner KYC objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00044]: partner_documents table, guard, storage policy, registration RPC, and KYC approval gate applied.';
END;
$$;

COMMIT;

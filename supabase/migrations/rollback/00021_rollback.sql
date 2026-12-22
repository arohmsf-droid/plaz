-- =============================================================================
-- PLAZ Rollback Script for Migration 00021 (STANDALONE — NEVER IN bootstrap_all.sql)
-- WARNING: Completed legal erasures and redacted audit logs are IRREVERSIBLE.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.product_tag_applications WHERE review_status = 'more_info_required') THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00021]: badge applications exist in more_info_required state.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.seller_documents WHERE legal_restriction_status = 'erased_legal_order')
     OR EXISTS (SELECT 1 FROM public.lab_reports WHERE legal_restriction_status = 'erased_legal_order') THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00021]: irreversible legal erasures exist — use forward-fix instead.';
  END IF;
END;
$$;

-- Restore pre-00021 policies before dropping dependent helper functions
DROP POLICY IF EXISTS awarded_badges_public_read ON public.awarded_verification_badges;
CREATE POLICY awarded_badges_public_read ON public.awarded_verification_badges
  FOR SELECT USING (status = 'approved' OR seller_id = public.current_seller_id() OR public.is_admin());

DROP POLICY IF EXISTS seller_documents_select ON public.seller_documents;
CREATE POLICY seller_documents_select ON public.seller_documents
  FOR SELECT USING (
    (document_scope = 'identity' AND (
      seller_id = public.current_seller_id()
      OR public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('finance_manager')
    ))
    OR (document_scope <> 'identity' AND (
      seller_id = public.current_seller_id()
      OR public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
      OR public.has_role('ops_manager')
    ))
  );
DROP POLICY IF EXISTS seller_documents_admin_update ON public.seller_documents;
CREATE POLICY seller_documents_admin_update ON public.seller_documents
  FOR UPDATE USING (
    public.has_role('super_admin') OR public.has_role('admin')
    OR (document_scope <> 'identity' AND (public.has_role('quality_inspector') OR public.has_role('verification_reviewer')))
  )
  WITH CHECK (
    public.has_role('super_admin') OR public.has_role('admin')
    OR (document_scope <> 'identity' AND (public.has_role('quality_inspector') OR public.has_role('verification_reviewer')))
  );
DROP POLICY IF EXISTS storage_verif_inspections_insert ON storage.objects;
CREATE POLICY storage_verif_inspections_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (storage.foldername(name))[3] = 'inspections'
    AND (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  );
DROP POLICY IF EXISTS storage_order_evidence_read ON storage.objects;
CREATE POLICY storage_order_evidence_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'order-evidence'
    AND (
      public.has_role('super_admin') OR public.has_role('admin')
      OR public.has_role('ops_manager') OR public.has_role('hub_manager')
      OR public.has_role('support_agent') OR public.has_role('finance_manager')
      OR public.has_role('quality_inspector')
      OR EXISTS (
        SELECT 1 FROM public.order_evidence oe
        WHERE oe.bucket_name = 'order-evidence'
          AND oe.storage_path = name
          AND oe.scan_status = 'clean'
          AND (
            public.seller_has_order(oe.order_id)
            OR (oe.customer_visible = TRUE AND public.customer_owns_order(oe.order_id))
            OR (oe.assignment_id IS NOT NULL AND EXISTS (
              SELECT 1 FROM public.delivery_assignments da
              WHERE da.id = oe.assignment_id AND da.delivery_partner_id = public.current_delivery_partner_id()
            ))
          )
      )
    )
  );

-- Restore exact pre-00021 Storage INSERT policies (from 00015_media_storage_architecture.sql)
-- WARNING: Removes the stricter UUID/extension filename regexes introduced by 00021.
DROP POLICY IF EXISTS storage_prod_staging_insert ON storage.objects;
CREATE POLICY storage_prod_staging_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-media-staging'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
DROP POLICY IF EXISTS storage_seller_media_insert ON storage.objects;
CREATE POLICY storage_seller_media_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-media'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
DROP POLICY IF EXISTS storage_verif_seller_docs_insert ON storage.objects;
CREATE POLICY storage_verif_seller_docs_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND (storage.foldername(name))[2] = 'originals'
    AND (storage.foldername(name))[3] = 'seller_docs'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
DROP POLICY IF EXISTS storage_identity_owner_insert ON storage.objects;
CREATE POLICY storage_identity_owner_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'identity-documents'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

-- Restore exact pre-00021 log_admin_audit() (from 00008_triggers_and_functions.sql:85-103)
-- and drop redact_audit_json() which was introduced by 00021.
-- WARNING: Restoring pre-00021 log_admin_audit() stops redacting PII in NEW audit_logs rows.
CREATE OR REPLACE FUNCTION public.log_admin_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    auth.uid(),
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(NEW.id::TEXT, OLD.id::TEXT),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;
REVOKE ALL ON FUNCTION public.log_admin_audit() FROM PUBLIC, anon, authenticated;
DROP FUNCTION IF EXISTS public.redact_audit_json(JSONB);

-- Restore exact pre-00021 validate_awarded_badge_evidence() (from 00009_security_hardening.sql:154-214)
CREATE OR REPLACE FUNCTION public.validate_awarded_badge_evidence()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_badge public.verification_badges%ROWTYPE;
  v_doc_ok BOOLEAN := FALSE;
  v_lab_ok BOOLEAN := FALSE;
  v_insp_ok BOOLEAN := FALSE;
BEGIN
  IF NEW.status <> 'approved' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_badge FROM public.verification_badges WHERE id = NEW.badge_id;
  IF NOT FOUND OR NOT v_badge.is_active THEN
    RAISE EXCEPTION 'Badge definition not found or inactive.';
  END IF;

  IF NEW.seller_document_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_doc_ok
      FROM public.seller_documents
     WHERE id = NEW.seller_document_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.lab_report_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_lab_ok
      FROM public.lab_reports
     WHERE id = NEW.lab_report_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.quality_inspection_id IS NOT NULL THEN
    SELECT (result = 'passed' AND (expires_at IS NULL OR expires_at > NOW()))
      INTO v_insp_ok
      FROM public.quality_inspections
     WHERE id = NEW.quality_inspection_id AND seller_id = NEW.seller_id;
  END IF;

  IF v_badge.requires_regulatory_document AND NOT COALESCE(v_doc_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired regulatory document.', v_badge.code;
  END IF;

  IF v_badge.requires_lab_report AND NOT COALESCE(v_lab_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired lab report.', v_badge.code;
  END IF;

  IF v_badge.requires_facility_inspection AND NOT COALESCE(v_insp_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires a passed, unexpired quality inspection.', v_badge.code;
  END IF;

  IF NEW.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Badge expiry date must be in the future.';
  END IF;

  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.validate_awarded_badge_evidence() FROM PUBLIC, anon, authenticated;

-- Restore exact pre-00021 get_public_customer_disclosures() (from 00015_media_storage_architecture.sql:568-604)
CREATE OR REPLACE FUNCTION public.get_public_customer_disclosures(
  p_product_id UUID DEFAULT NULL,
  p_seller_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id UUID,
  source_scope public.disclosure_source_scope,
  seller_id UUID,
  product_id UUID,
  batch_id UUID,
  facility_id UUID,
  display_title TEXT,
  document_type TEXT,
  issuing_authority TEXT,
  safe_reference_number TEXT,
  scope_disclaimer TEXT,
  issue_date DATE,
  testing_date DATE,
  expiry_date DATE,
  display_status TEXT,
  version INTEGER,
  published_at TIMESTAMPTZ
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public AS $$
  SELECT
    d.id, d.source_scope, d.seller_id, d.product_id, d.batch_id, d.facility_id,
    d.display_title, d.document_type, d.issuing_authority, d.safe_reference_number,
    d.scope_disclaimer, d.issue_date, d.testing_date, d.expiry_date,
    (chk.res->>'display_status')::TEXT AS display_status,
    d.version, d.published_at
  FROM public.customer_disclosures d
  CROSS JOIN LATERAL (SELECT public.check_disclosure_deliverability(d.id) AS res) chk
  WHERE (chk.res->>'deliverable')::BOOLEAN = TRUE
    AND (p_product_id IS NULL OR d.product_id = p_product_id)
    AND (p_seller_id IS NULL OR d.seller_id = p_seller_id)
  ORDER BY d.published_at DESC NULLS LAST, d.created_at DESC;
$$;

-- Restore exact pre-00021 legal_erase_evidence_pii() (from 00015_media_storage_architecture.sql:1045-1191)
CREATE OR REPLACE FUNCTION public.legal_erase_evidence_pii(
  p_table TEXT, p_id UUID, p_order_ref TEXT, p_reason TEXT
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE
  v_rows INTEGER := 0; v_bucket TEXT; v_path TEXT; v_thumb TEXT; v_paths TEXT[] := '{}';
  v_disc RECORD; v_queued INTEGER := 0; v_extra TEXT;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may execute legal erasure.';
  END IF;
  IF length(trim(COALESCE(p_order_ref, ''))) < 4 OR length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Formal legal order reference and reason are mandatory.';
  END IF;

  IF p_table = 'seller_documents' THEN
    UPDATE public.seller_documents
       SET document_number = NULL, premises_label = NULL, legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'lab_reports' THEN
    UPDATE public.lab_reports
       SET sample_id_label = NULL, review_notes = NULL, tested_parameters = '{}'::jsonb,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'quality_inspections' THEN
    SELECT evidence_paths INTO v_paths FROM public.quality_inspections WHERE id = p_id;
    UPDATE public.quality_inspections
       SET inspection_notes = NULL, checklist_json = '{}'::jsonb, evidence_paths = '{}',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW()
     WHERE id = p_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'seller_media' THEN
    UPDATE public.seller_media
       SET caption = NULL, is_public_disclosable = FALSE, legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(), archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING bucket_name, storage_path, thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', display_title = 'Removed under legal order',
           issuing_authority = NULL, safe_reference_number = NULL,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = trim(p_order_ref), legal_restriction_reason = trim(p_reason),
           legal_restricted_by = auth.uid(), legal_restricted_at = NOW(),
           revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Legal erasure order: ' || trim(p_order_ref),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id RETURNING disclosure_bucket, disclosure_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'db_pii_erased', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  -- Queue original object (deduplicated)
  IF v_bucket IS NOT NULL AND v_path IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.background_jobs
       WHERE job_type = 'storage_legal_erase'
         AND payload_json->>'bucket' = v_bucket
         AND payload_json->>'path' = v_path
         AND status IN ('queued', 'running', 'succeeded')
     ) THEN
    INSERT INTO public.background_jobs (job_type, payload_json)
    VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_path, 'order_ref', trim(p_order_ref)));
    v_queued := v_queued + 1;
  END IF;

  -- Queue thumbnail object if present (deduplicated)
  IF v_bucket IS NOT NULL AND v_thumb IS NOT NULL
     AND NOT EXISTS (
       SELECT 1 FROM public.background_jobs
       WHERE job_type = 'storage_legal_erase'
         AND payload_json->>'bucket' = v_bucket
         AND payload_json->>'path' = v_thumb
         AND status IN ('queued', 'running', 'succeeded')
     ) THEN
    INSERT INTO public.background_jobs (job_type, payload_json)
    VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_thumb, 'order_ref', trim(p_order_ref)));
    v_queued := v_queued + 1;
  END IF;

  -- Queue inspection evidence_paths objects if present (deduplicated)
  IF array_length(v_paths, 1) IS NOT NULL THEN
    FOREACH v_extra IN ARRAY v_paths LOOP
      IF v_extra IS NOT NULL AND NOT EXISTS (
        SELECT 1 FROM public.background_jobs
        WHERE job_type = 'storage_legal_erase'
          AND payload_json->>'bucket' = 'verification-documents'
          AND payload_json->>'path' = v_extra
          AND status IN ('queued', 'running', 'succeeded')
      ) THEN
        INSERT INTO public.background_jobs (job_type, payload_json)
        VALUES ('storage_legal_erase', jsonb_build_object('table', p_table, 'id', p_id, 'bucket', 'verification-documents', 'path', v_extra, 'order_ref', trim(p_order_ref)));
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  -- Revoke & queue EVERY linked customer disclosure copy (skip when p_table='customer_disclosures')
  IF p_table <> 'customer_disclosures' THEN
    FOR v_disc IN
      SELECT id, disclosure_bucket, disclosure_path FROM public.customer_disclosures
       WHERE source_table = p_table AND source_id = p_id
    LOOP
      UPDATE public.customer_disclosures
         SET status = 'revoked', display_title = 'Removed under legal order',
             issuing_authority = NULL, safe_reference_number = NULL,
             legal_restriction_status = 'erased_legal_order',
             legal_order_reference = trim(p_order_ref), revoked_by = auth.uid(), revoked_at = NOW(),
             revocation_reason = 'Legal erasure order: ' || trim(p_order_ref)
       WHERE id = v_disc.id;

      IF NOT EXISTS (
        SELECT 1 FROM public.background_jobs
        WHERE job_type = 'storage_legal_erase'
          AND payload_json->>'bucket' = v_disc.disclosure_bucket
          AND payload_json->>'path' = v_disc.disclosure_path
          AND status IN ('queued', 'running', 'succeeded')
      ) THEN
        INSERT INTO public.background_jobs (job_type, payload_json)
        VALUES ('storage_legal_erase', jsonb_build_object('table', 'customer_disclosures', 'id', v_disc.id, 'bucket', v_disc.disclosure_bucket, 'path', v_disc.disclosure_path, 'order_ref', trim(p_order_ref)));
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_ERASURE_DB_COMPLETE_STORAGE_QUEUED', p_table, p_id::TEXT,
    jsonb_build_object('order_ref', trim(p_order_ref), 'reason', trim(p_reason), 'storage_jobs_queued', v_queued,
      'backups_note', 'Encrypted backups roll off per retention schedule; non-PII audit record preserved.'));

  RETURN jsonb_build_object('found', TRUE, 'db_pii_erased', TRUE, 'storage_jobs_queued', v_queued);
END;
$$;

DROP VIEW IF EXISTS public.public_product_badges;
DROP FUNCTION IF EXISTS public.claim_background_jobs(TEXT, INTEGER, TEXT, INTEGER);
DROP INDEX IF EXISTS uq_background_jobs_active_dedup;
DROP TRIGGER IF EXISTS trg_docs_revoke_badges ON public.seller_documents;
DROP TRIGGER IF EXISTS trg_labs_revoke_badges ON public.lab_reports;
DROP TRIGGER IF EXISTS trg_insps_revoke_badges ON public.quality_inspections;
DROP FUNCTION IF EXISTS public.auto_revoke_badges_on_evidence_change();
DROP FUNCTION IF EXISTS public.is_badge_currently_valid(UUID);

DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['seller_documents','lab_reports','quality_inspections','seller_media','customer_disclosures','product_images','order_evidence']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_legal_lock ON public.%I;', t, t);
  END LOOP;
END;
$$;
DROP FUNCTION IF EXISTS public.enforce_legal_restriction_lock();
DROP TRIGGER IF EXISTS trg_product_active_tags_guard ON public.product_active_tags;
DROP FUNCTION IF EXISTS public.guard_product_active_tags();
DROP TRIGGER IF EXISTS trg_tag_apps_guard ON public.product_tag_applications;
DROP FUNCTION IF EXISTS public.guard_product_tag_application();
DROP POLICY IF EXISTS tag_apps_seller_resubmit_update ON public.product_tag_applications;

UPDATE storage.buckets SET file_size_limit = 5242880 WHERE id = 'product-media-staging';
ALTER TABLE public.product_images DROP CONSTRAINT IF EXISTS chk_product_images_size_3mb;
ALTER TABLE public.product_images DROP CONSTRAINT IF EXISTS chk_product_images_staging_bucket;
ALTER TABLE public.product_tag_applications DROP CONSTRAINT IF EXISTS fk_tag_apps_product_seller;
ALTER TABLE public.product_tag_applications DROP COLUMN IF EXISTS resubmission_count;
ALTER TABLE public.product_tag_applications DROP COLUMN IF EXISTS review_reason;
ALTER TABLE public.product_tag_applications DROP COLUMN IF EXISTS requested_documents_note;
ALTER TABLE public.product_tag_applications DROP COLUMN IF EXISTS review_status;
ALTER TABLE public.product_tag_applications DROP COLUMN IF EXISTS badge_id;
ALTER TABLE public.verification_badges DROP COLUMN IF EXISTS regulatory_only_if_fssai_category;
ALTER TABLE public.verification_badges DROP COLUMN IF EXISTS requires_organic_certificate;
DROP TYPE IF EXISTS public.badge_application_status;

COMMIT;

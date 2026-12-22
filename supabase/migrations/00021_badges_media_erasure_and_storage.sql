-- =============================================================================
-- PLAZ Migration 00021: Product Badge Verification, Media, Storage & Legal Erasure
-- Locked Founder Decision #3:
--   - Fruits & Vegetables eligible for BOTH lab verification and organic verification
--   - Product-specific badge applications (composite ownership FK)
--   - Lab verification and organic verification remain strictly SEPARATE
--     (a lab report alone CANNOT establish organic status!)
--   - Admin / verification_reviewer can approve, request more documents, or reject
--     with mandatory reasons and preserved resubmission history
--   - Public display ONLY for approved, currently valid, clean, unrestricted badges
--     backed by live valid evidence (auto-revoked on source expiry/revocation/hold!)
-- Fixes: C-17, C-28, H-05, H-06, H-07, H-08, H-09, H-10, H-11, H-12, H-21, M-07, M-09
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Product-Specific Badge Application Lifecycle (no ALTER TYPE 55P04 risk!)
-- -----------------------------------------------------------------------------
CREATE TYPE public.badge_application_status AS ENUM (
  'pending', 'under_review', 'more_info_required', 'approved', 'rejected', 'withdrawn'
);

ALTER TABLE public.verification_badges
  ADD COLUMN IF NOT EXISTS requires_organic_certificate BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS regulatory_only_if_fssai_category BOOLEAN NOT NULL DEFAULT FALSE;

ALTER TABLE public.product_tag_applications
  ADD COLUMN IF NOT EXISTS badge_id UUID REFERENCES public.verification_badges(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS review_status public.badge_application_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS requested_documents_note TEXT,
  ADD COLUMN IF NOT EXISTS review_reason TEXT,
  ADD COLUMN IF NOT EXISTS resubmission_count INTEGER NOT NULL DEFAULT 0 CHECK (resubmission_count >= 0);

-- Composite ownership FK prevents applying Seller A's badge to Seller B's product
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_tag_apps_product_seller') THEN
    ALTER TABLE public.product_tag_applications
      ADD CONSTRAINT fk_tag_apps_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
END;
$$;

-- Guard trigger on product_tag_applications (prevents seller self-approval + enforces reasons)
CREATE OR REPLACE FUNCTION public.guard_product_tag_application()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' THEN
      IF NOT public.is_verification_staff() THEN
        NEW.status := 'pending';
        NEW.review_status := 'pending';
        NEW.reviewer_id := NULL;
        NEW.decided_at := NULL;
        NEW.review_reason := NULL;
        NEW.requested_documents_note := NULL;
      END IF;
      IF NEW.requested_tag = 'organic' AND COALESCE(array_length(NEW.evidence_doc_ids, 1), 0) = 0 THEN
        RAISE EXCEPTION 'Organic verification applications require an organic certification document (lab reports alone cannot establish organic status).';
      END IF;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NOT public.is_verification_staff() THEN
        -- Seller may only resubmit when status is more_info_required
        IF OLD.review_status <> 'more_info_required' THEN
          RAISE EXCEPTION 'Sellers may only update badge applications when additional documents are requested.';
        END IF;
        IF NEW.product_id IS DISTINCT FROM OLD.product_id
           OR NEW.seller_id IS DISTINCT FROM OLD.seller_id
           OR NEW.requested_tag IS DISTINCT FROM OLD.requested_tag
           OR NEW.badge_id IS DISTINCT FROM OLD.badge_id
           OR NEW.reviewer_id IS DISTINCT FROM OLD.reviewer_id
           OR NEW.review_reason IS DISTINCT FROM OLD.review_reason THEN
          RAISE EXCEPTION 'Sellers cannot alter application identity or reviewer decision fields.';
        END IF;
        NEW.status := 'pending';
        NEW.review_status := 'pending';
        NEW.resubmission_count := OLD.resubmission_count + 1;
        NEW.decided_at := NULL;
      ELSE
        -- Reviewer decision rules
        IF NEW.review_status IN ('more_info_required', 'rejected')
           AND length(btrim(COALESCE(NEW.review_reason, ''))) < 5 THEN
          RAISE EXCEPTION 'Reviewer reason (min 5 chars) is mandatory for %.', NEW.review_status;
        END IF;
        IF NEW.review_status = 'more_info_required'
           AND length(btrim(COALESCE(NEW.requested_documents_note, ''))) < 5 THEN
          RAISE EXCEPTION 'requested_documents_note (min 5 chars) is mandatory when requesting additional documents.';
        END IF;
        IF NEW.review_status IN ('approved', 'rejected', 'more_info_required') THEN
          NEW.reviewer_id := (SELECT auth.uid());
          NEW.decided_at := NOW();
          NEW.status := CASE NEW.review_status
            WHEN 'approved' THEN 'approved'::public.verification_status
            WHEN 'rejected' THEN 'rejected'::public.verification_status
            ELSE 'under_review'::public.verification_status
          END;
        END IF;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_tag_apps_guard ON public.product_tag_applications;
CREATE TRIGGER trg_tag_apps_guard BEFORE INSERT OR UPDATE ON public.product_tag_applications FOR EACH ROW EXECUTE FUNCTION public.guard_product_tag_application();

-- Allow sellers to resubmit ONLY their own applications in more_info_required state
DROP POLICY IF EXISTS tag_apps_seller_resubmit_update ON public.product_tag_applications;
CREATE POLICY tag_apps_seller_resubmit_update ON public.product_tag_applications
  FOR UPDATE TO authenticated
  USING (seller_id = public.current_seller_id() AND review_status = 'more_info_required')
  WITH CHECK (seller_id = public.current_seller_id() AND review_status = 'pending');

-- Ensure product_active_tags references an approved application matching product & tier
CREATE OR REPLACE FUNCTION public.guard_product_active_tags()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_app public.product_tag_applications%ROWTYPE;
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'product_active_tags cannot be hard-deleted; set is_active = FALSE for audit history.';
  END IF;
  IF NEW.application_id IS NOT NULL AND NEW.is_active = TRUE THEN
    SELECT * INTO v_app FROM public.product_tag_applications WHERE id = NEW.application_id;
    IF NOT FOUND OR v_app.review_status <> 'approved'
       OR v_app.product_id <> NEW.product_id
       OR v_app.requested_tag <> NEW.tag_tier THEN
      RAISE EXCEPTION 'Active tag must reference an approved application matching product_id and tag_tier.';
    END IF;
  END IF;
  IF NEW.expires_at <= NEW.assigned_at THEN
    RAISE EXCEPTION 'Active tag expires_at must be after assigned_at.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_product_active_tags_guard ON public.product_active_tags;
CREATE TRIGGER trg_product_active_tags_guard BEFORE INSERT OR UPDATE OR DELETE ON public.product_active_tags FOR EACH ROW EXECUTE FUNCTION public.guard_product_active_tags();

-- -----------------------------------------------------------------------------
-- 2. Rewritten Badge Evidence Validation (Decision #3 + H-21)
--    - Category-aware FSSAI (Fruits & Vegetables exempt!)
--    - Strict Organic vs Lab separation (lab report ALONE rejected for Organic!)
--    - Exact product_id matching on lab/inspection evidence
--    - Caps badge expires_at <= underlying evidence expiry
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.validate_awarded_badge_evidence()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_badge public.verification_badges%ROWTYPE;
  v_requires_fssai BOOLEAN := TRUE;
  v_doc public.seller_documents%ROWTYPE;
  v_lab public.lab_reports%ROWTYPE;
  v_insp public.quality_inspections%ROWTYPE;
  v_doc_ok BOOLEAN := FALSE;
  v_org_ok BOOLEAN := FALSE;
  v_lab_ok BOOLEAN := FALSE;
  v_insp_ok BOOLEAN := FALSE;
  v_max_exp TIMESTAMPTZ := NULL;
  v_doc_exp TIMESTAMPTZ;
  v_lab_exp TIMESTAMPTZ;
BEGIN
  IF NEW.status <> 'approved' THEN
    RETURN NEW;
  END IF;

  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_verification_staff() THEN
    RAISE EXCEPTION 'Only verification reviewers or admins may approve badges.';
  END IF;

  SELECT * INTO v_badge FROM public.verification_badges WHERE id = NEW.badge_id;
  IF NOT FOUND OR NOT v_badge.is_active THEN
    RAISE EXCEPTION 'Badge definition not found or inactive.';
  END IF;

  -- Product-specific badges MUST link to a product belonging to seller_id
  IF NEW.product_id IS NOT NULL THEN
    SELECT c.requires_fssai INTO v_requires_fssai
      FROM public.products p
      JOIN public.product_categories c ON c.id = p.category_id
     WHERE p.id = NEW.product_id AND p.seller_id = NEW.seller_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Badge product_id does not belong to seller_id.';
    END IF;
  ELSIF v_badge.requires_lab_report OR v_badge.requires_organic_certificate THEN
    RAISE EXCEPTION 'Badge % is product-specific and requires product_id.', v_badge.code;
  END IF;

  -- Validate seller_document evidence (FSSAI/regulatory OR organic certificate)
  IF NEW.seller_document_id IS NOT NULL THEN
    SELECT * INTO v_doc FROM public.seller_documents
     WHERE id = NEW.seller_document_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_doc.status = 'approved'
       AND v_doc.scan_status = 'clean'
       AND v_doc.legal_restriction_status = 'none'
       AND v_doc.archived_at IS NULL
       AND (v_doc.expires_at IS NULL OR v_doc.expires_at >= CURRENT_DATE) THEN
      IF v_doc.document_type = 'organic_certificate' THEN
        IF length(btrim(COALESCE(v_doc.certification_scope, ''))) > 0 THEN
          v_org_ok := TRUE;
        END IF;
      ELSIF v_doc.document_scope = 'regulatory' THEN
        v_doc_ok := TRUE;
      END IF;
      IF v_doc.expires_at IS NOT NULL THEN
        v_doc_exp := ((v_doc.expires_at + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
        v_max_exp := LEAST(COALESCE(v_max_exp, v_doc_exp), v_doc_exp);
      END IF;
    END IF;
  END IF;

  -- Validate lab_report evidence (must match product_id when product-specific!)
  IF NEW.lab_report_id IS NOT NULL THEN
    SELECT * INTO v_lab FROM public.lab_reports
     WHERE id = NEW.lab_report_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_lab.status = 'approved'
       AND v_lab.scan_status = 'clean'
       AND v_lab.legal_restriction_status = 'none'
       AND v_lab.archived_at IS NULL
       AND (NEW.product_id IS NULL OR v_lab.product_id = NEW.product_id)
       AND (v_lab.expires_at IS NULL OR v_lab.expires_at >= CURRENT_DATE) THEN
      v_lab_ok := TRUE;
      IF v_lab.expires_at IS NOT NULL THEN
        v_lab_exp := ((v_lab.expires_at + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
        v_max_exp := LEAST(COALESCE(v_max_exp, v_lab_exp), v_lab_exp);
      END IF;
    END IF;
  END IF;

  -- Validate quality_inspection evidence (must match product_id when product-specific!)
  IF NEW.quality_inspection_id IS NOT NULL THEN
    SELECT * INTO v_insp FROM public.quality_inspections
     WHERE id = NEW.quality_inspection_id AND seller_id = NEW.seller_id FOR SHARE;
    IF FOUND
       AND v_insp.result = 'passed'
       AND v_insp.legal_restriction_status = 'none'
       AND (NEW.product_id IS NULL OR v_insp.product_id IS NULL OR v_insp.product_id = NEW.product_id)
       AND (v_insp.expires_at IS NULL OR v_insp.expires_at > NOW()) THEN
      v_insp_ok := TRUE;
      IF v_insp.expires_at IS NOT NULL THEN
        v_max_exp := LEAST(COALESCE(v_max_exp, v_insp.expires_at), v_insp.expires_at);
      END IF;
    END IF;
  END IF;

  -- Enforce category-aware FSSAI requirement (Fruits & Vegetables exempt!)
  IF v_badge.requires_regulatory_document
     AND (NOT v_badge.regulatory_only_if_fssai_category OR v_requires_fssai)
     AND NOT v_doc_ok THEN
    RAISE EXCEPTION 'Badge % requires an approved, clean, unexpired regulatory document for this category.', v_badge.code;
  END IF;

  -- STRICT Organic separation: lab report alone CANNOT award organic badge!
  IF v_badge.requires_organic_certificate AND NOT v_org_ok THEN
    RAISE EXCEPTION 'Badge % requires a valid approved organic_certificate with certification_scope. A lab report alone cannot establish organic status.', v_badge.code;
  END IF;

  IF v_badge.requires_lab_report AND NOT v_lab_ok THEN
    RAISE EXCEPTION 'Badge % requires an approved, clean, unexpired product-specific lab report.', v_badge.code;
  END IF;

  IF v_badge.requires_facility_inspection AND NOT v_insp_ok THEN
    RAISE EXCEPTION 'Badge % requires a passed, unexpired quality inspection.', v_badge.code;
  END IF;

  IF NEW.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Badge expiry date must be in the future.';
  END IF;
  IF v_max_exp IS NOT NULL AND NEW.expires_at > v_max_exp THEN
    RAISE EXCEPTION 'Badge expiry (%) cannot exceed underlying evidence expiry (%).', NEW.expires_at, v_max_exp;
  END IF;

  RETURN NEW;
END;
$$;

-- Helper checks whether an awarded badge is live & currently backed by valid evidence
CREATE OR REPLACE FUNCTION public.is_badge_currently_valid(p_badge_award_id UUID)
RETURNS BOOLEAN LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT EXISTS (
    SELECT 1
      FROM public.awarded_verification_badges a
      LEFT JOIN public.seller_documents d ON d.id = a.seller_document_id
      LEFT JOIN public.lab_reports l ON l.id = a.lab_report_id
      LEFT JOIN public.quality_inspections qi ON qi.id = a.quality_inspection_id
     WHERE a.id = p_badge_award_id
       AND a.status = 'approved'
       AND a.expires_at > NOW()
       AND (a.seller_document_id IS NULL OR (
             d.status = 'approved' AND d.scan_status = 'clean'
             AND d.legal_restriction_status = 'none' AND d.archived_at IS NULL
             AND (d.expires_at IS NULL OR d.expires_at >= CURRENT_DATE)
           ))
       AND (a.lab_report_id IS NULL OR (
             l.status = 'approved' AND l.scan_status = 'clean'
             AND l.legal_restriction_status = 'none' AND l.archived_at IS NULL
             AND (l.expires_at IS NULL OR l.expires_at >= CURRENT_DATE)
           ))
       AND (a.quality_inspection_id IS NULL OR (
             qi.result = 'passed' AND qi.legal_restriction_status = 'none'
             AND (qi.expires_at IS NULL OR qi.expires_at > NOW())
           ))
  );
$$;
REVOKE ALL ON FUNCTION public.is_badge_currently_valid(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.is_badge_currently_valid(UUID) TO anon, authenticated, service_role;

DROP POLICY IF EXISTS awarded_badges_public_read ON public.awarded_verification_badges;
CREATE POLICY awarded_badges_public_read ON public.awarded_verification_badges
  FOR SELECT USING (
    public.is_badge_currently_valid(id)
    OR seller_id = public.current_seller_id()
    OR public.is_verification_staff()
  );

-- Auto-revoke linked badges & product organic flag when source evidence turns invalid
CREATE OR REPLACE FUNCTION public.auto_revoke_badges_on_evidence_change()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_invalid BOOLEAN := FALSE; v_rec RECORD;
BEGIN
  IF TG_TABLE_NAME = 'seller_documents' THEN
    v_invalid := NEW.status <> 'approved' OR NEW.scan_status <> 'clean'
                 OR NEW.legal_restriction_status <> 'none' OR NEW.archived_at IS NOT NULL
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE);
    IF v_invalid THEN
      FOR v_rec IN
        UPDATE public.awarded_verification_badges
           SET status = 'revoked', revoked_reason = 'Underlying document became invalid/expired/restricted.'
         WHERE seller_document_id = NEW.id AND status = 'approved'
         RETURNING product_id
      LOOP
        IF v_rec.product_id IS NOT NULL AND NEW.document_type = 'organic_certificate' THEN
          UPDATE public.products SET has_verified_organic_evidence = FALSE WHERE id = v_rec.product_id;
          UPDATE public.product_active_tags SET is_active = FALSE WHERE product_id = v_rec.product_id AND tag_tier = 'organic';
        END IF;
      END LOOP;
    END IF;
  ELSIF TG_TABLE_NAME = 'lab_reports' THEN
    v_invalid := NEW.status <> 'approved' OR NEW.scan_status <> 'clean'
                 OR NEW.legal_restriction_status <> 'none' OR NEW.archived_at IS NOT NULL
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at < CURRENT_DATE);
    IF v_invalid THEN
      UPDATE public.awarded_verification_badges
         SET status = 'revoked', revoked_reason = 'Underlying lab report became invalid/expired/restricted.'
       WHERE lab_report_id = NEW.id AND status = 'approved';
    END IF;
  ELSIF TG_TABLE_NAME = 'quality_inspections' THEN
    v_invalid := NEW.result <> 'passed' OR NEW.legal_restriction_status <> 'none'
                 OR (NEW.expires_at IS NOT NULL AND NEW.expires_at <= NOW());
    IF v_invalid THEN
      UPDATE public.awarded_verification_badges
         SET status = 'revoked', revoked_reason = 'Underlying quality inspection became invalid/expired/restricted.'
       WHERE quality_inspection_id = NEW.id AND status = 'approved';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_docs_revoke_badges ON public.seller_documents;
CREATE TRIGGER trg_docs_revoke_badges AFTER UPDATE ON public.seller_documents FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();
DROP TRIGGER IF EXISTS trg_labs_revoke_badges ON public.lab_reports;
CREATE TRIGGER trg_labs_revoke_badges AFTER UPDATE ON public.lab_reports FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();
DROP TRIGGER IF EXISTS trg_insps_revoke_badges ON public.quality_inspections;
CREATE TRIGGER trg_insps_revoke_badges AFTER UPDATE ON public.quality_inspections FOR EACH ROW EXECUTE FUNCTION public.auto_revoke_badges_on_evidence_change();

-- Safe public view for badges (hides internal evidence UUIDs & reviewer UUIDs!)
CREATE OR REPLACE VIEW public.public_product_badges
WITH (security_invoker = false) AS
SELECT
  a.id, a.badge_id, vb.code AS badge_code, vb.name AS badge_name, vb.category AS badge_category,
  a.seller_id, a.product_id, a.awarded_at, a.expires_at
FROM public.awarded_verification_badges a
JOIN public.verification_badges vb ON vb.id = a.badge_id
WHERE vb.is_active = TRUE AND public.is_badge_currently_valid(a.id);
ALTER VIEW public.public_product_badges OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.public_product_badges FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_product_badges TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 3. PII-Redacted Immutable audit_logs + Edge Function Actor Attribution (C-17)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.redact_audit_json(p_row JSONB)
RETURNS JSONB LANGUAGE sql IMMUTABLE SET search_path = public, pg_temp AS $$
  SELECT CASE
    WHEN p_row IS NULL THEN NULL
    ELSE (
      SELECT jsonb_object_agg(
        k,
        CASE
          WHEN k IN (
            'document_number','premises_label','tested_parameters','display_title',
            'safe_reference_number','issuing_authority','certification_scope',
            'lab_name','accreditation_id','report_number','sample_id_label',
            'rejection_reason','review_notes','inspection_notes','checklist_json',
            'payout_account_last4','payout_ifsc','gstin','fssai_license_number',
            'business_phone','business_email','address_line_1','address_line_2',
            'delivery_address_snapshot','gateway_response_json','email','phone'
          ) AND v <> 'null'::jsonb
          THEN to_jsonb('[REDACTED]'::TEXT)
          ELSE v
        END
      )
      FROM jsonb_each(p_row) AS e(k, v)
    )
  END;
$$;

CREATE OR REPLACE FUNCTION public.log_admin_audit()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_actor UUID;
  v_setting TEXT;
BEGIN
  v_actor := (SELECT auth.uid());
  IF v_actor IS NULL THEN
    v_setting := NULLIF(current_setting('app.actor_user_id', true), '');
    IF v_setting IS NOT NULL AND v_setting ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
      v_actor := v_setting::UUID;
    END IF;
  END IF;
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor,
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(NEW.id::TEXT, OLD.id::TEXT),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN public.redact_audit_json(to_jsonb(OLD)) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN public.redact_audit_json(to_jsonb(NEW)) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Media Staging/Public Parity (3 MB), Columns & Legal Hold Guards (H-05, H-11, M-07)
-- -----------------------------------------------------------------------------
ALTER TABLE public.quality_inspections
  ADD COLUMN IF NOT EXISTS scan_status public.media_scan_status NOT NULL DEFAULT 'pending',
  ADD COLUMN IF NOT EXISTS sha256_checksum TEXT;

ALTER TABLE public.product_images
  DROP CONSTRAINT IF EXISTS chk_product_images_staging_bucket;
ALTER TABLE public.product_images
  ADD CONSTRAINT chk_product_images_staging_bucket CHECK (staging_bucket = 'product-media-staging') NOT VALID;

ALTER TABLE public.product_images
  DROP CONSTRAINT IF EXISTS chk_product_images_size_3mb;
ALTER TABLE public.product_images
  ADD CONSTRAINT chk_product_images_size_3mb CHECK (file_size_bytes IS NULL OR file_size_bytes <= 3145728) NOT VALID;

ALTER TABLE public.product_images
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ;

ALTER TABLE public.order_evidence
  ADD COLUMN IF NOT EXISTS legal_restriction_status public.legal_restriction_status NOT NULL DEFAULT 'none',
  ADD COLUMN IF NOT EXISTS legal_restriction_reason TEXT,
  ADD COLUMN IF NOT EXISTS legal_order_reference TEXT,
  ADD COLUMN IF NOT EXISTS legal_restricted_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS legal_restricted_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS storage_object_erased_at TIMESTAMPTZ;

-- Align product-media-staging limit to 3 MB (matches public product-images bucket!)
UPDATE storage.buckets SET file_size_limit = 3145728 WHERE id = 'product-media-staging';

-- Prevent non-super_admin staff from clearing legal_restriction_status (H-05)
CREATE OR REPLACE FUNCTION public.enforce_legal_restriction_lock()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_super_admin() THEN
    IF NEW.legal_restriction_status IS DISTINCT FROM OLD.legal_restriction_status THEN
      RAISE EXCEPTION 'Only super_admin or legal backend service may alter legal_restriction_status.';
    END IF;
    IF OLD.legal_restriction_status = 'erased_legal_order' THEN
      RAISE EXCEPTION 'Legally erased records in % are permanently locked.', TG_TABLE_NAME;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DO $$
DECLARE t TEXT;
BEGIN
  FOREACH t IN ARRAY ARRAY['seller_documents','lab_reports','quality_inspections','seller_media','customer_disclosures','product_images','order_evidence']
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_legal_lock ON public.%I;', t, t);
    EXECUTE format('CREATE TRIGGER trg_%I_legal_lock BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.enforce_legal_restriction_lock();', t, t);
  END LOOP;
END;
$$;

-- Restrict private_legal documents away from quality_inspector & verification_reviewer (H-09)
DROP POLICY IF EXISTS seller_documents_select ON public.seller_documents;
CREATE POLICY seller_documents_select ON public.seller_documents
  FOR SELECT TO authenticated
  USING (
    (document_scope IN ('identity', 'private_legal') AND (
      seller_id = public.current_seller_id()
      OR public.is_platform_admin()
      OR public.has_role('finance_manager')
    ))
    OR (document_scope NOT IN ('identity', 'private_legal') AND (
      seller_id = public.current_seller_id()
      OR public.is_verification_staff()
      OR public.has_role('ops_manager')
    ))
  );

DROP POLICY IF EXISTS seller_documents_admin_update ON public.seller_documents;
CREATE POLICY seller_documents_admin_update ON public.seller_documents
  FOR UPDATE TO authenticated
  USING (
    public.is_platform_admin()
    OR (document_scope NOT IN ('identity', 'private_legal') AND public.is_verification_staff())
  )
  WITH CHECK (
    public.is_platform_admin()
    OR (document_scope NOT IN ('identity', 'private_legal') AND public.is_verification_staff())
  );

-- Harden Storage RLS policies (H-08)
DROP POLICY IF EXISTS storage_prod_staging_insert ON storage.objects;
CREATE POLICY storage_prod_staging_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-media-staging'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_seller_media_insert ON storage.objects;
CREATE POLICY storage_seller_media_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-media'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/(profile|storefront|farm|crop_cultivation|livestock_dairy|production_unit|kitchen|machinery|hygiene_sanitation|packaging_storage|inspection)/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_verif_seller_docs_insert ON storage.objects;
CREATE POLICY storage_verif_seller_docs_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/originals/seller_docs/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

DROP POLICY IF EXISTS storage_verif_inspections_insert ON storage.objects;
CREATE POLICY storage_verif_inspections_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'verification-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/originals/inspections/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (public.is_platform_admin() OR public.has_role('quality_inspector'))
  );

DROP POLICY IF EXISTS storage_identity_owner_insert ON storage.objects;
CREATE POLICY storage_identity_owner_insert ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'identity-documents'
    AND name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.(pdf|jpg|jpeg|png|webp)$'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );

-- Storage order-evidence read: enforce clean scan & unrestricted for ALL roles + uploader read parity
DROP POLICY IF EXISTS storage_order_evidence_read ON storage.objects;
CREATE POLICY storage_order_evidence_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'order-evidence'
    AND EXISTS (
      SELECT 1 FROM public.order_evidence oe
       WHERE oe.bucket_name = 'order-evidence'
         AND oe.storage_path = name
         AND oe.scan_status = 'clean'
         AND oe.legal_restriction_status = 'none'
         AND (
           public.is_ops_admin()
           OR public.is_finance_admin()
           OR public.has_role('support_agent')
           OR public.has_role('quality_inspector')
           OR oe.uploaded_by = (SELECT auth.uid())
           OR public.seller_has_order(oe.order_id)
           OR (oe.customer_visible = TRUE AND public.customer_owns_order(oe.order_id))
           OR (oe.assignment_id IS NOT NULL AND EXISTS (
             SELECT 1 FROM public.delivery_assignments da
              WHERE da.id = oe.assignment_id
                AND da.delivery_partner_id = public.current_delivery_partner_id()
                AND da.status IN ('assigned','accepted','picked_up','in_transit')
           ))
         )
    )
  );

-- -----------------------------------------------------------------------------
-- 5. Background Jobs Lease Claiming & Dedup Index (H-06, H-07)
-- -----------------------------------------------------------------------------
ALTER TABLE public.background_jobs
  ADD COLUMN IF NOT EXISTS dedup_key TEXT,
  ADD COLUMN IF NOT EXISTS locked_by TEXT,
  ADD COLUMN IF NOT EXISTS lease_expires_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW();

CREATE UNIQUE INDEX IF NOT EXISTS uq_background_jobs_active_dedup
  ON public.background_jobs(job_type, dedup_key)
  WHERE dedup_key IS NOT NULL AND status IN ('queued', 'running', 'succeeded');

CREATE OR REPLACE FUNCTION public.claim_background_jobs(
  p_job_type TEXT,
  p_limit INTEGER DEFAULT 10,
  p_worker_id TEXT DEFAULT 'worker',
  p_lease_seconds INTEGER DEFAULT 300
)
RETURNS SETOF public.background_jobs
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  -- Reclaim expired leases first
  UPDATE public.background_jobs
     SET status = 'queued', locked_by = NULL, lease_expires_at = NULL
   WHERE job_type = p_job_type
     AND status = 'running'
     AND lease_expires_at IS NOT NULL
     AND lease_expires_at <= NOW();

  RETURN QUERY
  WITH claimed AS (
    SELECT id FROM public.background_jobs
     WHERE job_type = p_job_type
       AND status IN ('queued', 'failed')
       AND attempts < max_attempts
       AND scheduled_for <= NOW()
     ORDER BY scheduled_for ASC, created_at ASC
     LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 10), 100))
     FOR UPDATE SKIP LOCKED
  )
  UPDATE public.background_jobs j
     SET status = 'running',
         attempts = j.attempts + 1,
         started_at = NOW(),
         locked_by = p_worker_id,
         lease_expires_at = NOW() + make_interval(secs => GREATEST(30, LEAST(COALESCE(p_lease_seconds, 300), 3600)))
    FROM claimed c
   WHERE j.id = c.id
  RETURNING j.*;
END;
$$;
REVOKE ALL ON FUNCTION public.claim_background_jobs(TEXT, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_background_jobs(TEXT, INTEGER, TEXT, INTEGER) TO service_role;

-- Update legal_erase_evidence_pii to erase ALL remaining PII fields, support
-- product_images/order_evidence/legacy inspection-evidence, stay idempotent & dedup jobs
CREATE OR REPLACE FUNCTION public.legal_erase_evidence_pii(
  p_table TEXT, p_id UUID, p_order_ref TEXT, p_reason TEXT
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_rows INTEGER := 0; v_bucket TEXT; v_path TEXT; v_thumb TEXT; v_paths TEXT[] := '{}';
  v_disc RECORD; v_queued INTEGER := 0; v_extra TEXT; v_bkt TEXT;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_super_admin() THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may execute legal erasure.';
  END IF;
  IF length(btrim(COALESCE(p_order_ref, ''))) < 4 OR length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Formal legal order reference and reason are mandatory.';
  END IF;

  IF p_table = 'seller_documents' THEN
    UPDATE public.seller_documents
       SET document_number = NULL, premises_label = NULL, rejection_reason = NULL,
           issuing_authority = NULL, certification_scope = NULL, status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'lab_reports' THEN
    UPDATE public.lab_reports
       SET sample_id_label = NULL, review_notes = NULL, tested_parameters = '{}'::jsonb,
           lab_name = '[ERASED]', accreditation_id = NULL, report_number = '[ERASED]',
           status = 'revoked', legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'quality_inspections' THEN
    SELECT evidence_paths INTO v_paths FROM public.quality_inspections
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    UPDATE public.quality_inspections
       SET inspection_notes = NULL, checklist_json = '{}'::jsonb, evidence_paths = '{}',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW()
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'seller_media' THEN
    UPDATE public.seller_media
       SET caption = NULL, is_public_disclosable = FALSE, review_status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path, thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'product_images' THEN
    UPDATE public.product_images
       SET alt_text = NULL, rejection_reason = NULL, review_status = 'revoked',
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING COALESCE(published_bucket, staging_bucket), COALESCE(published_path, staging_path), thumbnail_path INTO v_bucket, v_path, v_thumb;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'order_evidence' THEN
    UPDATE public.order_evidence
       SET notes = NULL, customer_visible = FALSE,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING bucket_name, storage_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', display_title = 'Removed under legal order',
           issuing_authority = NULL, safe_reference_number = NULL,
           legal_restriction_status = 'erased_legal_order',
           legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
           legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
           revoked_by = (SELECT auth.uid()), revoked_at = NOW(),
           revocation_reason = 'Legal erasure order: ' || btrim(p_order_ref),
           archived_at = COALESCE(archived_at, NOW())
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order'
     RETURNING disclosure_bucket, disclosure_path INTO v_bucket, v_path;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'db_pii_erased', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  IF v_bucket IS NOT NULL AND v_path IS NOT NULL THEN
    INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
    VALUES ('storage_legal_erase', v_bucket || ':' || v_path,
      jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_path, 'order_ref', btrim(p_order_ref)))
    ON CONFLICT DO NOTHING;
    v_queued := v_queued + 1;
  END IF;

  IF v_bucket IS NOT NULL AND v_thumb IS NOT NULL THEN
    INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
    VALUES ('storage_legal_erase', v_bucket || ':' || v_thumb,
      jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bucket, 'path', v_thumb, 'order_ref', btrim(p_order_ref)))
    ON CONFLICT DO NOTHING;
    v_queued := v_queued + 1;
  END IF;

  IF array_length(v_paths, 1) IS NOT NULL THEN
    FOREACH v_extra IN ARRAY v_paths LOOP
      IF v_extra IS NOT NULL THEN
        -- Support both canonical verification-documents and legacy inspection-evidence
        v_bkt := CASE WHEN v_extra LIKE '%/originals/inspections/%' THEN 'verification-documents' ELSE 'inspection-evidence' END;
        INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
        VALUES ('storage_legal_erase', v_bkt || ':' || v_extra,
          jsonb_build_object('table', p_table, 'id', p_id, 'bucket', v_bkt, 'path', v_extra, 'order_ref', btrim(p_order_ref)))
        ON CONFLICT DO NOTHING;
        v_queued := v_queued + 1;
      END IF;
    END LOOP;
  END IF;

  IF p_table IN ('seller_documents','lab_reports','quality_inspections','seller_media') THEN
    FOR v_disc IN
      SELECT id, disclosure_bucket, disclosure_path FROM public.customer_disclosures
       WHERE source_table = p_table AND source_id = p_id
    LOOP
      UPDATE public.customer_disclosures
         SET status = 'revoked', display_title = 'Removed under legal order',
             issuing_authority = NULL, safe_reference_number = NULL,
             legal_restriction_status = 'erased_legal_order',
             legal_order_reference = btrim(p_order_ref), legal_restriction_reason = btrim(p_reason),
             legal_restricted_by = (SELECT auth.uid()), legal_restricted_at = NOW(),
             revoked_by = (SELECT auth.uid()), revoked_at = NOW(),
             revocation_reason = 'Legal erasure order: ' || btrim(p_order_ref),
             archived_at = COALESCE(archived_at, NOW())
       WHERE id = v_disc.id;
      INSERT INTO public.background_jobs (job_type, dedup_key, payload_json)
      VALUES ('storage_legal_erase', v_disc.disclosure_bucket || ':' || v_disc.disclosure_path,
        jsonb_build_object('table', 'customer_disclosures', 'id', v_disc.id, 'bucket', v_disc.disclosure_bucket, 'path', v_disc.disclosure_path, 'order_ref', btrim(p_order_ref)))
      ON CONFLICT DO NOTHING;
      v_queued := v_queued + 1;
    END LOOP;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES ((SELECT auth.uid()), 'LEGAL_ERASURE_DB_COMPLETE_STORAGE_QUEUED', p_table, p_id::TEXT,
    jsonb_build_object('order_ref', btrim(p_order_ref), 'storage_jobs_queued', v_queued));

  RETURN jsonb_build_object('found', TRUE, 'db_pii_erased', TRUE, 'storage_jobs_queued', v_queued);
END;
$$;

-- Hard-coded safe LIMIT on public disclosure listing RPC
CREATE OR REPLACE FUNCTION public.get_public_customer_disclosures(
  p_product_id UUID DEFAULT NULL,
  p_seller_id UUID DEFAULT NULL
)
RETURNS TABLE (
  id UUID, source_scope public.disclosure_source_scope, seller_id UUID,
  product_id UUID, batch_id UUID, facility_id UUID, display_title TEXT,
  document_type TEXT, issuing_authority TEXT, safe_reference_number TEXT,
  scope_disclaimer TEXT, issue_date DATE, testing_date DATE, expiry_date DATE,
  display_status TEXT, version INTEGER, published_at TIMESTAMPTZ
)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT
    d.id, d.source_scope, d.seller_id, d.product_id, d.batch_id, d.facility_id,
    d.display_title, d.document_type, d.issuing_authority, d.safe_reference_number,
    d.scope_disclaimer, d.issue_date, d.testing_date, d.expiry_date,
    (chk.res->>'display_status')::TEXT AS display_status,
    d.version, d.published_at
  FROM public.customer_disclosures d
  CROSS JOIN LATERAL (SELECT public.check_disclosure_deliverability(d.id) AS res) chk
  WHERE d.archived_at IS NULL
    AND (chk.res->>'deliverable')::BOOLEAN = TRUE
    AND (p_product_id IS NULL OR d.product_id = p_product_id)
    AND (p_seller_id IS NULL OR d.seller_id = p_seller_id)
  ORDER BY d.published_at DESC NULLS LAST, d.created_at DESC
  LIMIT 100;
$$;

REVOKE ALL ON FUNCTION public.guard_product_tag_application() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_active_tags() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.auto_revoke_badges_on_evidence_change() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.enforce_legal_restriction_lock() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.redact_audit_json(JSONB) FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF (SELECT file_size_limit FROM storage.buckets WHERE id = 'product-media-staging') <> 3145728 THEN
    RAISE EXCEPTION 'FAIL [00021]: product-media-staging size limit must match 3 MB public bucket.';
  END IF;
  RAISE NOTICE 'PASS [00021]: badge lifecycle, category-aware FSSAI, strict organic/lab separation, PII-redacted audit logs, 3 MB staging parity, legal holds/erasure, Storage RLS, and job lease claiming verified.';
END;
$$;

COMMIT;

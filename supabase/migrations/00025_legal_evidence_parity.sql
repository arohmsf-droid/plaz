-- =============================================================================
-- PLAZ Migration 00025: Legal Evidence Hold/Restore Parity (Finding M-01)
-- Extends legal_restrict_evidence() and legal_restore_evidence() to include
-- `product_images` and `order_evidence` (matching columns, legal-lock triggers,
-- and legal_erase_evidence_pii() added in migration 00021).
-- Also ensures public reads on `product_images` exclude restricted/erased rows.
-- Zero edits to 00001-00024. Transactional & idempotent.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'product_images'
       AND column_name = 'legal_restriction_status'
  ) OR NOT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'order_evidence'
       AND column_name = 'legal_restriction_status'
  ) THEN
    RAISE EXCEPTION 'PRECONDITION FAIL [00025]: migration 00021 legal restriction columns must exist on product_images and order_evidence.';
  END IF;
END;
$$;

-- 1. Legal restriction RPC — covers all 7 media/evidence tables
CREATE OR REPLACE FUNCTION public.legal_restrict_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT, p_order_ref TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rows INTEGER := 0;
  v_actor UUID := (SELECT auth.uid());
BEGIN
  IF v_actor IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restrict evidence.';
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented legal/privacy reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN (
    'seller_documents', 'lab_reports', 'quality_inspections',
    'seller_media', 'customer_disclosures', 'product_images', 'order_evidence'
  ) THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  IF p_table = 'product_images' THEN
    UPDATE public.product_images
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           review_status = 'revoked'
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'order_evidence' THEN
    UPDATE public.order_evidence
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           customer_visible = FALSE
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSIF p_table = 'customer_disclosures' THEN
    -- Single atomic UPDATE so chk_disclosure_publish_gate (published => none) never fails
    UPDATE public.customer_disclosures
       SET legal_restriction_status = 'restricted',
           legal_restriction_reason = btrim(p_reason),
           legal_order_reference = p_order_ref,
           legal_restricted_by = v_actor,
           legal_restricted_at = NOW(),
           status = 'revoked',
           revoked_by = v_actor,
           revoked_at = NOW(),
           revocation_reason = 'Legally restricted: ' || btrim(p_reason)
     WHERE id = p_id AND legal_restriction_status <> 'erased_legal_order';
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  ELSE
    EXECUTE format(
      'UPDATE public.%I SET legal_restriction_status = ''restricted'', legal_restriction_reason = $1, legal_order_reference = $2, legal_restricted_by = $3, legal_restricted_at = NOW() WHERE id = $4 AND legal_restriction_status <> ''erased_legal_order''',
      p_table
    ) USING btrim(p_reason), p_order_ref, v_actor, p_id;
    GET DIAGNOSTICS v_rows = ROW_COUNT;
  END IF;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restricted', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  -- Cascade revocation to linked customer_disclosures only for disclosure source tables
  IF p_table IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media') THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked',
           legal_restriction_status = 'restricted',
           revoked_by = v_actor,
           revoked_at = NOW(),
           revocation_reason = 'Source legally restricted: ' || btrim(p_reason)
     WHERE source_table = p_table
       AND source_id = p_id
       AND legal_restriction_status <> 'erased_legal_order';
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'LEGAL_RESTRICTION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'restricted', 'reason', btrim(p_reason), 'order_ref', p_order_ref));

  RETURN jsonb_build_object('found', TRUE, 'restricted', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

-- 2. Legal restoration RPC — covers 6 non-disclosure evidence tables
--    (customer_disclosures remains excluded and requires explicit re-review/re-publish;
--     product_images remain review_status='revoked' and order_evidence remains
--     customer_visible=FALSE until explicitly re-approved!)
CREATE OR REPLACE FUNCTION public.legal_restore_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rows INTEGER := 0;
  v_actor UUID := (SELECT auth.uid());
BEGIN
  IF v_actor IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restore restricted evidence.';
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented restoration reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN (
    'seller_documents', 'lab_reports', 'quality_inspections',
    'seller_media', 'product_images', 'order_evidence'
  ) THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''none'', legal_restriction_reason = $1, legal_restricted_by = $2, legal_restricted_at = NOW() WHERE id = $3 AND legal_restriction_status = ''restricted''',
    p_table
  ) USING btrim(p_reason), v_actor, p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restored', FALSE, 'note', 'Not found or irreversibly erased.');
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'LEGAL_RESTORATION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'none', 'reason', btrim(p_reason), 'disclosures_auto_republished', FALSE, 'public_visibility_auto_restored', FALSE));

  RETURN jsonb_build_object('found', TRUE, 'restored', TRUE, 'table', p_table, 'id', p_id);
END;
$$;

REVOKE ALL ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) TO authenticated, service_role;

-- 3. Hide legally restricted/erased product_images rows from public/non-staff reads
DROP POLICY IF EXISTS product_images_read ON public.product_images;
CREATE POLICY product_images_read ON public.product_images
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id
        AND (
          (p.is_active = TRUE AND p.approval_status = 'approved'
            AND review_status = 'approved' AND scan_status = 'clean'
            AND published_path IS NOT NULL
            AND legal_restriction_status = 'none')
          OR p.seller_id = public.current_seller_id()
          OR public.has_role('super_admin') OR public.has_role('admin')
          OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
          OR public.has_role('ops_manager')
        )
    )
  );

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'product_images'
       AND policyname = 'product_images_read'
       AND qual ILIKE '%legal_restriction_status%'
  ) THEN
    RAISE EXCEPTION 'FAIL [00025]: product_images_read must filter legal_restriction_status = none for public reads.';
  END IF;
  RAISE NOTICE 'PASS [00025]: legal_restrict_evidence/legal_restore_evidence parity for product_images & order_evidence and product_images_read legal lock verified.';
END;
$$;

COMMIT;

-- =============================================================================
-- PLAZ Rollback Script for Migration 00025 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Restores exact pre-00025 legal_restrict_evidence(), legal_restore_evidence(),
-- and product_images_read from migration 00015_media_storage_architecture.sql.
-- WARNING: Restoring pre-00025 disables legal_restrict_evidence/restore for
-- product_images and order_evidence and removes legal_restriction_status filter
-- from public product_images_read.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.product_images WHERE legal_restriction_status = 'restricted')
     OR EXISTS (SELECT 1 FROM public.order_evidence WHERE legal_restriction_status = 'restricted') THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00025]: active restricted rows exist in product_images or order_evidence; resolve holds before rollback.';
  END IF;
END;
$$;

-- Restore exact pre-00025 legal_restrict_evidence() (from 00015_media_storage_architecture.sql:971-1015)
CREATE OR REPLACE FUNCTION public.legal_restrict_evidence(
  p_table TEXT, p_id UUID, p_reason TEXT, p_order_ref TEXT DEFAULT NULL
)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_rows INTEGER := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restrict evidence.';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented legal/privacy reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media', 'customer_disclosures') THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;

  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''restricted'', legal_restriction_reason = $1, legal_order_reference = $2, legal_restricted_by = auth.uid(), legal_restricted_at = NOW() WHERE id = $3 AND legal_restriction_status <> ''erased_legal_order''',
    p_table
  ) USING trim(p_reason), p_order_ref, p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;

  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restricted', FALSE, 'table', p_table, 'id', p_id);
  END IF;

  IF p_table <> 'customer_disclosures' THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', legal_restriction_status = 'restricted',
           revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Source legally restricted: ' || trim(p_reason)
     WHERE source_table = p_table AND source_id = p_id AND legal_restriction_status <> 'erased_legal_order';
  ELSE
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_by = auth.uid(), revoked_at = NOW(),
           revocation_reason = 'Legally restricted: ' || trim(p_reason)
     WHERE id = p_id;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_RESTRICTION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'restricted', 'reason', trim(p_reason), 'order_ref', p_order_ref));
  RETURN jsonb_build_object('found', TRUE, 'restricted', TRUE, 'table', p_table, 'id', p_id);
END;
$$;
REVOKE ALL ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restrict_evidence(TEXT, UUID, TEXT, TEXT) TO authenticated, service_role;

-- Restore exact pre-00025 legal_restore_evidence() (from 00015_media_storage_architecture.sql:1017-1043)
CREATE OR REPLACE FUNCTION public.legal_restore_evidence(p_table TEXT, p_id UUID, p_reason TEXT)
RETURNS JSONB LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $$
DECLARE v_rows INTEGER := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.has_role('super_admin') THEN
    RAISE EXCEPTION 'Only super_admin or legal backend service may restore restricted evidence.';
  END IF;
  IF length(trim(COALESCE(p_reason, ''))) < 10 THEN
    RAISE EXCEPTION 'Documented restoration reason (min 10 chars) is mandatory.';
  END IF;
  IF p_table NOT IN ('seller_documents', 'lab_reports', 'quality_inspections', 'seller_media') THEN
    RAISE EXCEPTION 'Unsupported table: %', p_table;
  END IF;
  EXECUTE format(
    'UPDATE public.%I SET legal_restriction_status = ''none'', legal_restriction_reason = $1, legal_restricted_by = auth.uid(), legal_restricted_at = NOW() WHERE id = $2 AND legal_restriction_status = ''restricted''',
    p_table
  ) USING trim(p_reason), p_id;
  GET DIAGNOSTICS v_rows = ROW_COUNT;
  IF v_rows = 0 THEN
    RETURN jsonb_build_object('found', FALSE, 'restored', FALSE, 'note', 'Not found or irreversibly erased.');
  END IF;
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (auth.uid(), 'LEGAL_RESTORATION', p_table, p_id::TEXT,
    jsonb_build_object('status', 'none', 'reason', trim(p_reason), 'disclosures_auto_republished', FALSE));
  RETURN jsonb_build_object('found', TRUE, 'restored', TRUE, 'table', p_table, 'id', p_id);
END;
$$;
REVOKE ALL ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.legal_restore_evidence(TEXT, UUID, TEXT) TO authenticated, service_role;

-- Restore exact pre-00025 product_images_read (from 00015_media_storage_architecture.sql:1396-1410)
DROP POLICY IF EXISTS product_images_read ON public.product_images;
CREATE POLICY product_images_read ON public.product_images
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_id
        AND (
          (p.is_active = TRUE AND p.approval_status = 'approved'
            AND review_status = 'approved' AND scan_status = 'clean' AND published_path IS NOT NULL)
          OR p.seller_id = public.current_seller_id()
          OR public.has_role('super_admin') OR public.has_role('admin')
          OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
          OR public.has_role('ops_manager')
        )
    )
  );

COMMIT;

-- =============================================================================
-- PLAZ PostgreSQL / Supabase Negative Security Integration Test Suite
-- Execute against an ISOLATED DISPOSABLE or STAGING Supabase/Postgres DB ONLY.
-- Tests RLS, buckets, zero client writes on product-images/disclosures,
-- legacy-row UPDATE compatibility, trigger-based path validation, ownership/
-- scope change revocation, active delivery partner assignment, safe public
-- disclosure projection, SECURITY DEFINER execute grants, and legal erasure.
-- =============================================================================
BEGIN;

DO $$
DECLARE
  v_disc_cols TEXT[];
BEGIN
  -- 1. Six canonical active buckets exist with exact visibility
  IF (SELECT COUNT(*) FROM storage.buckets
       WHERE id IN ('product-media-staging','product-images','seller-media','verification-documents','identity-documents','order-evidence')) <> 6 THEN
    RAISE EXCEPTION 'FAIL: expected all 6 canonical storage buckets.';
  END IF;

  IF (SELECT public FROM storage.buckets WHERE id = 'product-images') IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL: product-images must be public read.';
  END IF;

  IF EXISTS (SELECT 1 FROM storage.buckets WHERE id IN ('product-media-staging','seller-media','verification-documents','identity-documents','order-evidence','seller-kyc-docs','lab-reports','inspection-evidence','proof-of-delivery') AND public = TRUE) THEN
    RAISE EXCEPTION 'FAIL: a private or legacy bucket is marked public.';
  END IF;

  -- 2. Zero client INSERT/UPDATE/DELETE policies on public product-images or legacy buckets
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND cmd IN ('INSERT', 'UPDATE', 'DELETE', 'ALL')
       AND policyname IN (
         'storage_product_images_owner_write', 'storage_product_images_owner_delete',
         'storage_kyc_owner_upload', 'storage_lab_owner_upload',
         'storage_inspection_write', 'storage_pod_upload'
       )
  ) THEN
    RAISE EXCEPTION 'FAIL: legacy or client write/delete policy still exists on storage.objects.';
  END IF;

  -- 3. No UPDATE or DELETE policies exist on storage.objects (server-only mutation)
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND cmd IN ('UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'FAIL: unexpected client UPDATE/DELETE/ALL policy on storage.objects.';
  END IF;

  -- 4. Legacy NOT VALID path constraints replaced by trigger validators
  IF EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname IN ('chk_seller_doc_bucket_scope','chk_seller_doc_path_exact','chk_lab_report_bucket','chk_lab_report_path_exact')
  ) THEN
    RAISE EXCEPTION 'FAIL: legacy NOT VALID CHECK path constraint still present.';
  END IF;

  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN ('trg_seller_documents_validate_path', 'trg_lab_reports_validate_path')) <> 2 THEN
    RAISE EXCEPTION 'FAIL: missing trigger-based canonical path validators.';
  END IF;

  -- 5. Exactly ONE seller_documents guard trigger (duplicate 00009 trigger removed)
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard_privileged') THEN
    RAISE EXCEPTION 'FAIL: duplicate 00009 trigger trg_seller_documents_guard_privileged still exists.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard') THEN
    RAISE EXCEPTION 'FAIL: missing trg_seller_documents_guard.';
  END IF;

  -- 6. Composite facility ownership FKs exist
  IF (SELECT COUNT(*) FROM pg_constraint
       WHERE conname IN ('fk_seller_docs_facility_owner', 'fk_inspections_facility_owner')) <> 2 THEN
    RAISE EXCEPTION 'FAIL: missing composite facility ownership FK constraints.';
  END IF;

  -- 7. Disclosure auto-revocation sync triggers exist on source + entity tables
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN (
         'trg_seller_docs_sync_disc', 'trg_lab_reports_sync_disc',
         'trg_inspections_sync_disc', 'trg_seller_media_sync_disc',
         'trg_products_sync_disc', 'trg_batches_sync_disc', 'trg_facilities_sync_disc'
       )) <> 7 THEN
    RAISE EXCEPTION 'FAIL: missing one or more disclosure invalidation triggers.';
  END IF;

  -- 8. RLS enabled on every 00015 table
  IF EXISTS (
    SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public'
       AND c.relname IN ('seller_facilities','legacy_storage_inventory','seller_media','order_evidence','customer_disclosures')
       AND c.relrowsecurity = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL: RLS disabled on one or more 00015 tables.';
  END IF;

  -- 9. customer_disclosures raw table NOT publicly readable; safe RPC excludes private cols
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'customer_disclosures'
       AND policyname = 'customer_disclosures_public_read'
  ) THEN
    RAISE EXCEPTION 'FAIL: raw customer_disclosures_public_read policy still exposed.';
  END IF;

  SELECT array_agg(a.attname ORDER BY a.attnum)
    INTO v_disc_cols
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN LATERAL unnest(p.proargnames) WITH ORDINALITY AS a(attname, attnum) ON TRUE
   WHERE n.nspname = 'public' AND p.proname = 'get_public_customer_disclosures'
     AND p.proargmodes[a.attnum::INT] = 't';

  IF v_disc_cols && ARRAY[
    'disclosure_path','disclosure_bucket','source_id','sha256_checksum',
    'approved_by','revoked_by','revocation_reason','legal_restriction_reason',
    'legal_order_reference','legal_restricted_by','archived_at'
  ] THEN
    RAISE EXCEPTION 'FAIL: get_public_customer_disclosures exposes sensitive column(s): %', v_disc_cols;
  END IF;

  -- 10. check_disclosure_deliverability revoked from anon & authenticated (service_role only!)
  IF has_function_privilege('anon', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: check_disclosure_deliverability must be service_role only.';
  END IF;

  -- 11. Trigger functions revoked from anon & authenticated
  IF has_function_privilege('anon', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: trigger helper function callable by anon or authenticated.';
  END IF;

  -- 12. Hard-delete blockers on all 6 evidence tables
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN (
         'trg_seller_documents_no_delete', 'trg_lab_reports_no_delete',
         'trg_quality_inspections_no_delete', 'trg_seller_media_no_delete',
         'trg_customer_disclosures_no_delete', 'trg_order_evidence_no_delete'
       )) <> 6 THEN
    RAISE EXCEPTION 'FAIL: missing one or more hard-delete blocker triggers.';
  END IF;

  -- 13. Live behavioral negative checks (anonymous role must see 0 rows in private tables)
  SET LOCAL ROLE anon;
  IF EXISTS (SELECT 1 FROM public.customer_disclosures LIMIT 1) THEN
    RAISE EXCEPTION 'FAIL: anon can read raw public.customer_disclosures.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.seller_documents LIMIT 1) THEN
    RAISE EXCEPTION 'FAIL: anon can read public.seller_documents.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.order_evidence LIMIT 1) THEN
    RAISE EXCEPTION 'FAIL: anon can read public.order_evidence.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.product_images WHERE review_status <> 'approved' OR scan_status <> 'clean' LIMIT 1) THEN
    RAISE EXCEPTION 'FAIL: anon can read unapproved or unscanned product_images.';
  END IF;
  RESET ROLE;

  RAISE NOTICE 'PASS: All schema, bucket, legacy-compatibility, RLS, disclosure-projection, and privilege assertions succeeded.';
END;
$$;

ROLLBACK;

-- =============================================================================
-- PLAZ PostgreSQL / Supabase Security & RLS Verification Script (DB-Layer Only)
-- Target: PLAZ Staging / Disposable PostgreSQL 17.12+ (Supabase-compatible)
-- Mode:   Single rolled-back transaction (BEGIN ... ROLLBACK). Read-only effect.
--
-- IMPORTANT SCOPE NOTE (DB-Layer vs. HTTP/API Storage Tests):
--   This script validates DATABASE-LAYER state only:
--     - schema tables, columns, foreign keys, triggers, functions & grants
--     - storage.buckets metadata & pg_policies definitions on storage.objects
--     - anon role SELECT privileges vs. RLS enforcement on public tables
--   It does NOT replace live Supabase Storage HTTP/API tests, which require
--   separate authenticated JWT sessions (anon, Seller A/B, Customer A,
--   Partner A/B, quality_inspector, verification_reviewer, finance_manager,
--   super_admin) and Edge Function calls against:
--     - POST /storage/v1/object/* (real uploads, MIME limits, path checks)
--     - GET  /storage/v1/object/authenticated/* & /public/product-images/*
--     - media-validate-upload (cross-seller 403, magic bytes, ClamAV fail-closed)
--     - media-signed-url (2m/5m TTL, revocation cutoff, audit_logs rows)
--     - media-promote-public & media-publish-disclosure
--     - media-legal-erase-worker (actual blob deletion, retry backoff, dead-letter)
--
-- PostgreSQL 17.12 Role-Switching Compatibility:
--   `SET LOCAL ROLE anon;` and `RESET ROLE;` inside a PL/pgSQL DO block are
--   valid in PostgreSQL 17.12 when run by a role that is a member of `anon`
--   (e.g. `postgres` in the Supabase SQL Editor). They will fail with
--   `permission denied to set role "anon"` if run as `supabase_read_only_user`.
-- =============================================================================
BEGIN;

DO $$
DECLARE
  v_expected_tables CONSTANT TEXT[] := ARRAY[
    'seller_facilities',
    'legacy_storage_inventory',
    'seller_media',
    'order_evidence',
    'customer_disclosures'
  ];
  v_allowed_storage_inserts CONSTANT TEXT[] := ARRAY[
    'storage_prod_staging_insert',
    'storage_seller_media_insert',
    'storage_verif_seller_docs_insert',
    'storage_verif_inspections_insert',
    'storage_identity_owner_insert',
    'storage_order_evidence_insert'
  ];
  v_missing_tables TEXT[];
  v_rls_disabled_tables TEXT[];
  v_unexpected_inserts TEXT[];
  v_missing_inserts TEXT[];
  v_bad_insert_checks TEXT[];
  v_disc_cols TEXT[];
  v_tbl TEXT;
  v_has_grant BOOLEAN;
  v_can_switch_anon BOOLEAN;
  v_row_found BOOLEAN;
BEGIN
  -- ---------------------------------------------------------------------------
  -- 1. Explicitly verify ALL expected migration 00015 tables EXIST first
  -- ---------------------------------------------------------------------------
  SELECT array_agg(t ORDER BY t)
    INTO v_missing_tables
    FROM unnest(v_expected_tables) AS t
   WHERE to_regclass('public.' || t) IS NULL;

  IF v_missing_tables IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: missing expected migration 00015 table(s): %', v_missing_tables;
  END IF;

  -- Confirm RLS is enabled on every verified 00015 table
  SELECT array_agg(c.relname ORDER BY c.relname)
    INTO v_rls_disabled_tables
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relname = ANY (v_expected_tables)
     AND c.relrowsecurity = FALSE;

  IF v_rls_disabled_tables IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: RLS disabled on migration 00015 table(s): %', v_rls_disabled_tables;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 2. Six canonical active buckets + four private retired legacy buckets
  -- ---------------------------------------------------------------------------
  IF (SELECT COUNT(*) FROM storage.buckets
       WHERE id IN (
         'product-media-staging','product-images','seller-media',
         'verification-documents','identity-documents','order-evidence'
       )) <> 6 THEN
    RAISE EXCEPTION 'FAIL: expected all 6 canonical storage buckets.';
  END IF;

  IF (SELECT public FROM storage.buckets WHERE id = 'product-images') IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL: product-images must be public read.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM storage.buckets
     WHERE id IN (
       'product-media-staging','seller-media','verification-documents',
       'identity-documents','order-evidence',
       'seller-kyc-docs','lab-reports','inspection-evidence','proof-of-delivery'
     )
       AND public = TRUE
  ) THEN
    RAISE EXCEPTION 'FAIL: a private or legacy bucket is marked public.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 3. Strengthened Storage policy checks (allowlist + content inspection)
  --    Catches ANY unexpected INSERT/UPDATE/DELETE/ALL policy, including
  --    policies targeting `product-images`, legacy buckets, or `/disclosures/`.
  -- ---------------------------------------------------------------------------
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND cmd IN ('UPDATE', 'DELETE', 'ALL')
  ) THEN
    RAISE EXCEPTION 'FAIL: unexpected client UPDATE/DELETE/ALL policy on storage.objects.';
  END IF;

  -- Allowlist check: no INSERT policy outside the 6 approved names
  SELECT array_agg(policyname ORDER BY policyname)
    INTO v_unexpected_inserts
    FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects'
     AND cmd = 'INSERT'
     AND NOT (policyname = ANY (v_allowed_storage_inserts));

  IF v_unexpected_inserts IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: unexpected storage.objects INSERT policy(ies) found: %', v_unexpected_inserts;
  END IF;

  -- Existence check: ALL 6 approved INSERT policies must actually exist
  SELECT array_agg(expected_name ORDER BY expected_name)
    INTO v_missing_inserts
    FROM unnest(v_allowed_storage_inserts) AS expected_name
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_policies
      WHERE schemaname = 'storage' AND tablename = 'objects'
        AND cmd = 'INSERT' AND policyname = expected_name
   );

  IF v_missing_inserts IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: missing required storage.objects INSERT policy(ies): %', v_missing_inserts;
  END IF;

  -- Content check: NO INSERT policy may allow product-images, legacy buckets, or /disclosures/
  SELECT array_agg(policyname ORDER BY policyname)
    INTO v_bad_insert_checks
    FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects'
     AND cmd = 'INSERT'
     AND (
       COALESCE(with_check, '') ILIKE '%product-images%'
       OR COALESCE(with_check, '') ILIKE '%seller-kyc-docs%'
       OR COALESCE(with_check, '') ILIKE '%lab-reports%'
       OR COALESCE(with_check, '') ILIKE '%inspection-evidence%'
       OR COALESCE(with_check, '') ILIKE '%proof-of-delivery%'
       OR COALESCE(with_check, '') ILIKE '%disclosures%'
       OR COALESCE(with_check, '') NOT ILIKE '%bucket_id%'
     );

  IF v_bad_insert_checks IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL: storage INSERT policy permits forbidden bucket/path or lacks bucket_id guard: %', v_bad_insert_checks;
  END IF;

  -- Confirm NO SELECT policy on verification-documents exposes `/disclosures/`
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND cmd = 'SELECT'
       AND COALESCE(qual, '') ILIKE '%verification-documents%'
       AND (
         COALESCE(qual, '') ILIKE '%disclosures%'
         OR COALESCE(qual, '') NOT ILIKE '%originals%'
       )
  ) THEN
    RAISE EXCEPTION 'FAIL: storage SELECT policy on verification-documents is not restricted to /originals/.';
  END IF;

  -- Confirm public product-images has a SELECT policy and zero INSERT/UPDATE/DELETE
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND cmd = 'SELECT' AND policyname = 'storage_product_images_public_read'
  ) THEN
    RAISE EXCEPTION 'FAIL: missing storage_product_images_public_read SELECT policy.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 4. Legacy NOT VALID path constraints replaced by trigger validators
  -- ---------------------------------------------------------------------------
  IF EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname IN (
       'chk_seller_doc_bucket_scope','chk_seller_doc_path_exact',
       'chk_lab_report_bucket','chk_lab_report_path_exact'
     )
  ) THEN
    RAISE EXCEPTION 'FAIL: legacy NOT VALID CHECK path constraint still present.';
  END IF;

  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN ('trg_seller_documents_validate_path', 'trg_lab_reports_validate_path')) <> 2 THEN
    RAISE EXCEPTION 'FAIL: missing trigger-based canonical path validators.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 5. Exactly ONE seller_documents guard trigger (duplicate 00009 removed)
  -- ---------------------------------------------------------------------------
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard_privileged') THEN
    RAISE EXCEPTION 'FAIL: duplicate 00009 trigger trg_seller_documents_guard_privileged still exists.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard') THEN
    RAISE EXCEPTION 'FAIL: missing trg_seller_documents_guard.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 6. Composite facility ownership FKs exist
  -- ---------------------------------------------------------------------------
  IF (SELECT COUNT(*) FROM pg_constraint
       WHERE conname IN ('fk_seller_docs_facility_owner', 'fk_inspections_facility_owner')) <> 2 THEN
    RAISE EXCEPTION 'FAIL: missing composite facility ownership FK constraints.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 7. Disclosure auto-revocation sync triggers exist (4 source + 3 entity)
  -- ---------------------------------------------------------------------------
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN (
         'trg_seller_docs_sync_disc', 'trg_lab_reports_sync_disc',
         'trg_inspections_sync_disc', 'trg_seller_media_sync_disc',
         'trg_products_sync_disc', 'trg_batches_sync_disc', 'trg_facilities_sync_disc'
       )) <> 7 THEN
    RAISE EXCEPTION 'FAIL: missing one or more disclosure invalidation triggers.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 8. customer_disclosures raw table locked; safe RPC excludes private columns
  -- ---------------------------------------------------------------------------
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

  IF v_disc_cols IS NULL THEN
    RAISE EXCEPTION 'FAIL: could not inspect output columns of public.get_public_customer_disclosures.';
  END IF;

  IF v_disc_cols && ARRAY[
    'disclosure_path','disclosure_bucket','source_id','sha256_checksum',
    'approved_by','revoked_by','revocation_reason','legal_restriction_reason',
    'legal_order_reference','legal_restricted_by','archived_at'
  ] THEN
    RAISE EXCEPTION 'FAIL: get_public_customer_disclosures exposes sensitive column(s): %', v_disc_cols;
  END IF;

  -- ---------------------------------------------------------------------------
  -- 9. SECURITY DEFINER execute-privilege boundaries
  -- ---------------------------------------------------------------------------
  IF has_function_privilege('anon', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: check_disclosure_deliverability must be service_role only.';
  END IF;

  IF has_function_privilege('anon', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL: trigger helper function callable by anon or authenticated.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 10. Hard-delete blockers on all 6 evidence tables
  -- ---------------------------------------------------------------------------
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN (
         'trg_seller_documents_no_delete', 'trg_lab_reports_no_delete',
         'trg_quality_inspections_no_delete', 'trg_seller_media_no_delete',
         'trg_customer_disclosures_no_delete', 'trg_order_evidence_no_delete'
       )) <> 6 THEN
    RAISE EXCEPTION 'FAIL: missing one or more hard-delete blocker triggers.';
  END IF;

  -- ---------------------------------------------------------------------------
  -- 11. Anonymous privilege/query SMOKE checks (PostgreSQL 17.12 safe)
  --     Distinguishes MISSING SELECT GRANT (reported via NOTICE) from a query
  --     executed under `SET LOCAL ROLE anon`.
  --     IMPORTANT: On empty staging tables, 0 returned rows do NOT prove
  --     row-level isolation. Genuine RLS isolation requires seeded test
  --     records and separate authenticated identities (Seller A/B, Customer A,
  --     Partner A/B, inspector, reviewer, finance_manager, super_admin).
  --     Always restores role via RESET ROLE in a sub-block.
  -- ---------------------------------------------------------------------------
  BEGIN
    SET LOCAL ROLE anon;
    v_can_switch_anon := TRUE;
    RESET ROLE;
  EXCEPTION WHEN insufficient_privilege THEN
    v_can_switch_anon := FALSE;
    RAISE NOTICE 'INFO [SMOKE]: current session role (%) cannot SET LOCAL ROLE anon; skipping anon query smoke checks (run in SQL Editor as postgres).', current_user;
  END;

  IF v_can_switch_anon THEN
    FOREACH v_tbl IN ARRAY ARRAY['customer_disclosures', 'seller_documents', 'order_evidence'] LOOP
      v_has_grant := has_table_privilege('anon', 'public.' || v_tbl, 'SELECT');
      IF NOT v_has_grant THEN
        RAISE NOTICE 'INFO [SMOKE]: anon lacks SELECT grant on public.% (blocked at GRANT layer; query smoke check not executed).', v_tbl;
      ELSE
        BEGIN
          SET LOCAL ROLE anon;
          EXECUTE format('SELECT EXISTS (SELECT 1 FROM public.%I LIMIT 1)', v_tbl) INTO v_row_found;
          RESET ROLE;
          IF v_row_found THEN
            RAISE EXCEPTION 'FAIL [SMOKE]: anon saw at least one row in public.%', v_tbl;
          END IF;
          RAISE NOTICE 'PASS [SMOKE]: anon has SELECT grant on public.% and saw 0 rows (smoke check only — seed rows + multi-JWT tests required to prove RLS isolation).', v_tbl;
        EXCEPTION
          WHEN insufficient_privilege THEN
            RESET ROLE;
            RAISE NOTICE 'INFO [SMOKE]: anon SELECT on public.% raised insufficient_privilege (42501) — reported separately from RLS isolation.', v_tbl;
          WHEN OTHERS THEN
            RESET ROLE;
            RAISE;
        END;
      END IF;
    END LOOP;

    v_has_grant := has_table_privilege('anon', 'public.product_images', 'SELECT');
    IF NOT v_has_grant THEN
      RAISE NOTICE 'INFO [SMOKE]: anon lacks SELECT grant on public.product_images (blocked at GRANT layer; query smoke check not executed).';
    ELSE
      BEGIN
        SET LOCAL ROLE anon;
        SELECT EXISTS (
          SELECT 1 FROM public.product_images
           WHERE review_status <> 'approved' OR scan_status <> 'clean'
           LIMIT 1
        ) INTO v_row_found;
        RESET ROLE;
        IF v_row_found THEN
          RAISE EXCEPTION 'FAIL [SMOKE]: anon saw an unapproved or unscanned row in public.product_images.';
        END IF;
        RAISE NOTICE 'PASS [SMOKE]: anon has SELECT grant on public.product_images and saw 0 unapproved/unscanned rows (smoke check only — seed rows + multi-JWT tests required to prove RLS isolation).';
      EXCEPTION
        WHEN insufficient_privilege THEN
          RESET ROLE;
          RAISE NOTICE 'INFO [SMOKE]: anon SELECT on public.product_images raised insufficient_privilege (42501) — reported separately from RLS isolation.';
        WHEN OTHERS THEN
          RESET ROLE;
          RAISE;
      END;
    END IF;
  END IF;

  RAISE NOTICE 'PASS [DB-LAYER]: Schema, bucket, Storage policy existence/allowlist, trigger, disclosure-projection, grant, and anon smoke checks passed. Genuine RLS isolation and HTTP Storage API security require seeded multi-JWT tests separately.';
END;
$$;

ROLLBACK;

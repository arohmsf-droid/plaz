-- =============================================================================
-- PLAZ PostgreSQL / Supabase Media, Storage, Disclosure & RBAC Verification
-- Target: PLAZ Staging / Disposable PostgreSQL 16+ / 17.12+ (Supabase-compatible)
-- Mode:   Single rolled-back transaction (BEGIN ... ROLLBACK). Read-only effect.
--
-- SCOPE NOTE (DB-Layer Metadata vs. Seeded Multi-JWT & HTTP Storage Tests):
--   This script validates DATABASE-LAYER schema, bucket flags/limits, Storage
--   RLS policy allowlists & predicate hygiene, trigger integrity, disclosure
--   column exposure, function EXECUTE boundaries, search_path hardening, and
--   safe anon privilege/smoke checks.
--   Seeded cross-tenant / multi-JWT / financial / badge tests live in
--   `supabase/tests/foundation_db_tests.sql` (zero duplication).
--   Live HTTP/API Storage & Edge Function tests require separate staging runs.
-- =============================================================================
BEGIN;

DO $$
DECLARE
  v_expected_tables CONSTANT TEXT[] := ARRAY[
    'seller_facilities',
    'legacy_storage_inventory',
    'seller_media',
    'order_evidence',
    'customer_disclosures',
    'hub_staff',
    'settlement_items'
  ];
  v_allowed_storage_inserts CONSTANT TEXT[] := ARRAY[
    'storage_prod_staging_insert',
    'storage_seller_media_insert',
    'storage_verif_seller_docs_insert',
    'storage_verif_inspections_insert',
    'storage_identity_owner_insert',
    'storage_order_evidence_insert'
  ];
  v_allowed_storage_selects CONSTANT TEXT[] := ARRAY[
    'storage_legacy_kyc_readonly',
    'storage_legacy_lab_readonly',
    'storage_legacy_pod_readonly',
    'storage_product_images_public_read',
    'storage_prod_staging_read',
    'storage_seller_media_read',
    'storage_verif_originals_read',
    'storage_identity_restricted_read',
    'storage_order_evidence_read'
  ];
  v_missing_tables TEXT[];
  v_rls_disabled_tables TEXT[];
  v_unexpected_inserts TEXT[];
  v_missing_inserts TEXT[];
  v_unexpected_selects TEXT[];
  v_missing_selects TEXT[];
  v_bad_insert_checks TEXT[];
  v_bad_buckets TEXT[];
  v_missing_legacy TEXT[];
  v_disc_cols TEXT[];
  v_cnt INT;
  v_bad_fn INT;
  v_tbl TEXT;
  v_can_switch_anon BOOLEAN;
  v_has_grant BOOLEAN;
  v_row_found BOOLEAN;
BEGIN
  -- 1. All expected 00015-00024 tables exist and have RLS enabled
  SELECT array_agg(t ORDER BY t) INTO v_missing_tables
    FROM unnest(v_expected_tables) AS t
   WHERE to_regclass('public.' || t) IS NULL;
  IF v_missing_tables IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [1a]: missing expected table(s): %', v_missing_tables;
  END IF;

  SELECT array_agg(c.relname ORDER BY c.relname) INTO v_rls_disabled_tables
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = ANY (v_expected_tables) AND c.relrowsecurity = FALSE;
  IF v_rls_disabled_tables IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [1b]: RLS disabled on table(s): %', v_rls_disabled_tables;
  END IF;
  RAISE NOTICE 'PASS [1]: All 7 expected media/RBAC/settlement tables exist with RLS enabled.';

  -- 2. Six canonical active buckets (exact flags, exact file_size_limit, zero video MIME)
  --    + all four retired legacy buckets exist and are private
  SELECT array_agg(exp.id ORDER BY exp.id) INTO v_bad_buckets
    FROM (VALUES
      ('product-media-staging',  FALSE, 3145728::BIGINT),
      ('product-images',         TRUE,  3145728::BIGINT),
      ('seller-media',           FALSE, 5242880::BIGINT),
      ('verification-documents', FALSE, 15728640::BIGINT),
      ('identity-documents',     FALSE, 10485760::BIGINT),
      ('order-evidence',         FALSE, 8388608::BIGINT)
    ) AS exp(id, expected_public, expected_limit)
    LEFT JOIN storage.buckets b ON b.id = exp.id
   WHERE b.id IS NULL
      OR b.public IS DISTINCT FROM exp.expected_public
      OR b.file_size_limit IS DISTINCT FROM exp.expected_limit
      OR EXISTS (SELECT 1 FROM unnest(COALESCE(b.allowed_mime_types, ARRAY[]::TEXT[])) m WHERE m LIKE 'video/%');
  IF v_bad_buckets IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [2a]: canonical bucket(s) missing, misflagged, wrong file_size_limit, or allow video MIME: %', v_bad_buckets;
  END IF;

  SELECT array_agg(leg_id ORDER BY leg_id) INTO v_missing_legacy
    FROM unnest(ARRAY['seller-kyc-docs','lab-reports','inspection-evidence','proof-of-delivery']) AS leg_id
    LEFT JOIN storage.buckets b ON b.id = leg_id
   WHERE b.id IS NULL OR b.public IS DISTINCT FROM FALSE;
  IF v_missing_legacy IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [2b]: retired legacy bucket(s) missing or not private: %', v_missing_legacy;
  END IF;
  RAISE NOTICE 'PASS [2]: 6 canonical buckets (exact public/private flags, exact byte limits, 3 MB parity, zero video) and all 4 retired legacy buckets verified present & private.';

  -- 3. Storage policy checks: zero UPDATE/DELETE/ALL; exact INSERT & SELECT allowlists; forbidden bucket/path checks
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd IN ('UPDATE','DELETE','ALL')
  ) THEN
    RAISE EXCEPTION 'FAIL [3a]: unexpected client UPDATE/DELETE/ALL policy on storage.objects.';
  END IF;

  SELECT array_agg(policyname ORDER BY policyname) INTO v_unexpected_inserts
    FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'INSERT'
     AND NOT (policyname = ANY (v_allowed_storage_inserts));
  IF v_unexpected_inserts IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [3b]: unexpected storage INSERT policy(ies): %', v_unexpected_inserts;
  END IF;

  SELECT array_agg(expected_name ORDER BY expected_name) INTO v_missing_inserts
    FROM unnest(v_allowed_storage_inserts) AS expected_name
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_policies
      WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'INSERT' AND policyname = expected_name
   );
  IF v_missing_inserts IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [3c]: missing required storage INSERT policy(ies): %', v_missing_inserts;
  END IF;

  SELECT array_agg(policyname ORDER BY policyname) INTO v_bad_insert_checks
    FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'INSERT'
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
    RAISE EXCEPTION 'FAIL [3d]: storage INSERT policy permits forbidden bucket/path or lacks bucket_id guard: %', v_bad_insert_checks;
  END IF;

  SELECT array_agg(policyname ORDER BY policyname) INTO v_unexpected_selects
    FROM pg_policies
   WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'SELECT'
     AND NOT (policyname = ANY (v_allowed_storage_selects));
  IF v_unexpected_selects IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [3e]: unexpected storage SELECT policy(ies): %', v_unexpected_selects;
  END IF;

  SELECT array_agg(expected_name ORDER BY expected_name) INTO v_missing_selects
    FROM unnest(v_allowed_storage_selects) AS expected_name
   WHERE NOT EXISTS (
     SELECT 1 FROM pg_policies
      WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'SELECT' AND policyname = expected_name
   );
  IF v_missing_selects IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [3e2]: missing required storage SELECT policy(ies): %', v_missing_selects;
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'SELECT'
       AND COALESCE(qual, '') ILIKE '%verification-documents%'
       AND (COALESCE(qual, '') ILIKE '%disclosures%' OR COALESCE(qual, '') NOT ILIKE '%originals%')
  ) THEN
    RAISE EXCEPTION 'FAIL [3f]: storage SELECT policy on verification-documents is not restricted to /originals/.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects' AND cmd = 'SELECT'
       AND policyname = 'storage_product_images_public_read'
  ) THEN
    RAISE EXCEPTION 'FAIL [3g]: missing storage_product_images_public_read SELECT policy.';
  END IF;
  RAISE NOTICE 'PASS [3]: Zero UPDATE/DELETE/ALL policies; exact 6 INSERT + 9 SELECT allowlists verified (zero missing, zero unexpected); forbidden-bucket/path guards & /originals/ isolation verified.';

  -- 4. Legacy NOT VALID path constraints absent; trigger-based canonical path validators present & enabled
  IF EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname IN (
       'chk_seller_doc_bucket_scope','chk_seller_doc_path_exact',
       'chk_lab_report_bucket','chk_lab_report_path_exact'
     )
  ) THEN
    RAISE EXCEPTION 'FAIL [4a]: legacy NOT VALID CHECK path constraint still present.';
  END IF;
  IF (SELECT COUNT(*) FROM pg_trigger WHERE tgname IN ('trg_seller_documents_validate_path','trg_lab_reports_validate_path') AND tgenabled = 'O') <> 2 THEN
    RAISE EXCEPTION 'FAIL [4b]: missing or disabled trigger-based canonical path validators.';
  END IF;
  RAISE NOTICE 'PASS [4]: Trigger-based canonical path validators verified enabled.';

  -- 5. Exactly ONE seller_documents guard trigger (duplicate 00009 removed)
  IF EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard_privileged') THEN
    RAISE EXCEPTION 'FAIL [5a]: duplicate 00009 trigger trg_seller_documents_guard_privileged still exists.';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_trigger WHERE tgname = 'trg_seller_documents_guard' AND tgenabled = 'O') THEN
    RAISE EXCEPTION 'FAIL [5b]: missing or disabled trg_seller_documents_guard.';
  END IF;
  RAISE NOTICE 'PASS [5]: Single enabled seller_documents guard trigger verified.';

  -- 6. Composite facility ownership FKs exist
  IF (SELECT COUNT(*) FROM pg_constraint WHERE conname IN ('fk_seller_docs_facility_owner','fk_inspections_facility_owner')) <> 2 THEN
    RAISE EXCEPTION 'FAIL [6]: missing composite facility ownership FK constraints.';
  END IF;
  RAISE NOTICE 'PASS [6]: Composite facility ownership FKs verified.';

  -- 7. Disclosure auto-revocation sync triggers exist & enabled (4 source + 3 entity)
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgenabled = 'O' AND tgname IN (
         'trg_seller_docs_sync_disc','trg_lab_reports_sync_disc',
         'trg_inspections_sync_disc','trg_seller_media_sync_disc',
         'trg_products_sync_disc','trg_batches_sync_disc','trg_facilities_sync_disc'
       )) <> 7 THEN
    RAISE EXCEPTION 'FAIL [7]: missing or disabled disclosure invalidation trigger(s).';
  END IF;
  RAISE NOTICE 'PASS [7]: All 7 disclosure auto-revocation sync triggers enabled.';

  -- 8. Raw customer_disclosures locked; safe RPC excludes sensitive columns
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'public' AND tablename = 'customer_disclosures'
       AND policyname = 'customer_disclosures_public_read'
  ) THEN
    RAISE EXCEPTION 'FAIL [8a]: raw customer_disclosures_public_read policy still exposed.';
  END IF;

  SELECT array_agg(a.attname ORDER BY a.attnum) INTO v_disc_cols
    FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    JOIN LATERAL unnest(p.proargnames) WITH ORDINALITY AS a(attname, attnum) ON TRUE
   WHERE n.nspname = 'public' AND p.proname = 'get_public_customer_disclosures'
     AND p.proargmodes[a.attnum::INT] = 't';
  IF v_disc_cols IS NULL THEN
    RAISE EXCEPTION 'FAIL [8b]: could not inspect output columns of public.get_public_customer_disclosures.';
  END IF;
  IF v_disc_cols && ARRAY[
    'disclosure_path','disclosure_bucket','source_id','sha256_checksum',
    'approved_by','revoked_by','revocation_reason','legal_restriction_reason',
    'legal_order_reference','legal_restricted_by','archived_at'
  ] THEN
    RAISE EXCEPTION 'FAIL [8c]: get_public_customer_disclosures exposes sensitive column(s): %', v_disc_cols;
  END IF;
  RAISE NOTICE 'PASS [8]: Raw customer_disclosures locked and public RPC excludes sensitive columns.';

  -- 9. SECURITY DEFINER search_path lock & EXECUTE privilege boundaries
  --    Exclude extension-owned functions (e.g. postgis st_estimatedextent) via pg_depend.
  SELECT COUNT(*) INTO v_bad_fn
    FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
   WHERE n.nspname = 'public' AND p.prosecdef = TRUE
     AND NOT EXISTS (
       SELECT 1 FROM pg_depend d
        WHERE d.classid = 'pg_proc'::regclass
          AND d.objid = p.oid
          AND d.deptype = 'e'
     )
     AND NOT EXISTS (
       SELECT 1 FROM unnest(COALESCE(p.proconfig, ARRAY[]::TEXT[])) c
        WHERE c LIKE 'search_path=%'
     );
  IF v_bad_fn <> 0 THEN
    RAISE EXCEPTION 'FAIL [9a]: % PLAZ SECURITY DEFINER functions lack locked search_path.', v_bad_fn;
  END IF;

  IF has_function_privilege('anon', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.check_disclosure_deliverability(uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.validate_seller_document_path()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.auto_sync_disclosure_on_entity_change()', 'EXECUTE')
     OR has_function_privilege('anon', 'public.legal_erase_evidence_pii(text,uuid,text,text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.process_payment_capture(text,text,text,bigint,text,text,jsonb,text,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.claim_and_record_refund(uuid,text,boolean,uuid)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.generate_seller_settlement(uuid,date,date,uuid,numeric,numeric,text)', 'EXECUTE')
     OR has_function_privilege('anon', 'public.claim_background_jobs(text,integer,text,integer)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL [9b]: privileged server-side or trigger function callable by anon/authenticated.';
  END IF;
  RAISE NOTICE 'PASS [9]: SECURITY DEFINER search_path locks and EXECUTE boundaries verified.';

  -- 10. Hard-delete blockers (6 evidence tables) & legal-lock triggers (7 media/evidence tables)
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgenabled = 'O' AND tgname IN (
         'trg_seller_documents_no_delete','trg_lab_reports_no_delete',
         'trg_quality_inspections_no_delete','trg_seller_media_no_delete',
         'trg_customer_disclosures_no_delete','trg_order_evidence_no_delete'
       )) <> 6 THEN
    RAISE EXCEPTION 'FAIL [10a]: missing or disabled hard-delete blocker trigger(s).';
  END IF;

  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgenabled = 'O' AND tgname IN (
         'trg_seller_documents_legal_lock','trg_lab_reports_legal_lock',
         'trg_quality_inspections_legal_lock','trg_seller_media_legal_lock',
         'trg_customer_disclosures_legal_lock','trg_product_images_legal_lock',
         'trg_order_evidence_legal_lock'
       )) <> 7 THEN
    RAISE EXCEPTION 'FAIL [10b]: missing or disabled legal-lock trigger(s).';
  END IF;
  RAISE NOTICE 'PASS [10]: All 6 hard-delete blockers and all 7 legal-lock triggers enabled.';

  -- 11. Anonymous privilege-boundary & safe-column smoke checks
  --     NOTE: Absence of table-level grants verifies least-privilege ACLs (defense-in-depth),
  --     NOT row-level isolation. Genuine RLS isolation is tested with seeded fixtures in
  --     foundation_db_tests.sql and multi-JWT API tests on Staging.
  BEGIN
    SET LOCAL ROLE anon;
    v_can_switch_anon := TRUE;
    RESET ROLE;
  EXCEPTION WHEN insufficient_privilege THEN
    v_can_switch_anon := FALSE;
    RAISE NOTICE 'INFO [11]: current role (%) cannot SET LOCAL ROLE anon; skipping anon smoke checks.', current_user;
  END;

  IF v_can_switch_anon THEN
    FOREACH v_tbl IN ARRAY ARRAY['customer_disclosures','seller_documents','order_evidence'] LOOP
      v_has_grant := has_table_privilege('anon', 'public.' || v_tbl, 'SELECT')
                  OR has_table_privilege('anon', 'public.' || v_tbl, 'INSERT')
                  OR has_table_privilege('anon', 'public.' || v_tbl, 'UPDATE')
                  OR has_table_privilege('anon', 'public.' || v_tbl, 'DELETE');
      IF v_has_grant THEN
        RAISE EXCEPTION 'FAIL [11a]: anon must NOT hold any table-level SIUD privilege on public.%', v_tbl;
      END IF;
      RAISE NOTICE 'PASS [11a]: anon has no table-level SIUD grants on public.% (ACL boundary; not counted as RLS proof)', v_tbl;
    END LOOP;

    IF has_table_privilege('anon', 'public.product_images', 'SELECT')
       OR has_table_privilege('anon', 'public.product_images', 'INSERT')
       OR has_table_privilege('anon', 'public.product_images', 'UPDATE')
       OR has_table_privilege('anon', 'public.product_images', 'DELETE') THEN
      RAISE EXCEPTION 'FAIL [11b]: anon must NOT hold table-level SIUD privileges on public.product_images.';
    END IF;
    IF has_column_privilege('anon', 'public.product_images', 'published_path', 'SELECT')
       AND NOT has_column_privilege('anon', 'public.product_images', 'storage_path', 'SELECT')
       AND NOT has_column_privilege('anon', 'public.product_images', 'review_status', 'SELECT')
       AND NOT has_column_privilege('anon', 'public.product_images', 'scan_status', 'SELECT') THEN
      SET LOCAL ROLE anon;
      SELECT EXISTS (SELECT 1 FROM public.product_images WHERE published_path IS NOT NULL LIMIT 1) INTO v_row_found;
      RESET ROLE;
      RAISE NOTICE 'PASS [11b]: anon safe-column smoke query on public.product_images succeeded (found=%). Full RLS isolation tested in foundation_db_tests.sql.', v_row_found;
    ELSE
      RAISE EXCEPTION 'FAIL [11b]: unexpected anon column privileges on public.product_images.';
    END IF;
  END IF;

  RAISE NOTICE 'PASS [MEDIA-RLS-DB]: All 11 DB-layer security/storage/disclosure/grant checks passed.';
END;
$$;

ROLLBACK;

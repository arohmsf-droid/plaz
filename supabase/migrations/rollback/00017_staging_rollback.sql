-- =============================================================================
-- PLAZ Staging-ONLY Rollback Script for Migration 00017
-- File: supabase/migrations/rollback/00017_staging_rollback.sql
-- Status: STANDALONE MANUAL ROLLBACK — NEVER INCLUDED IN bootstrap_all.sql
--
-- WARNING / ASSUMPTIONS:
--   1. This script is NOT a universal rollback.
--   2. It restores ONLY the specific pre-00017 ACL snapshot captured on
--      PLAZ Staging (project ref: dtnjmavceiuetxethepu) on 2026-12-21:
--        {postgres=arwdDxtm/postgres,anon=Dxtm/postgres,
--         authenticated=Dxtm/postgres,service_role=Dxtm/postgres}
--   3. Do NOT run this script on PLAZ Production or any other database without
--      first capturing that database's own pre-migration `pg_class.relacl`
--      and `pg_attribute.attacl` snapshot and adjusting the restore block.
--   4. Executing this rollback re-introduces HTTP 403 (PostgreSQL 42501) on
--      all 66 PLAZ application tables through PostgREST.
--   5. Explicitly leaves `public.spatial_ref_sys`, `geography_columns`, and
--      `geometry_columns` untouched.
-- =============================================================================

BEGIN;

-- 1. Explicitly revoke all grants on the two public views introduced by 00017, then drop them
DO $$
BEGIN
  IF to_regclass('public.public_seller_profiles') IS NOT NULL THEN
    REVOKE ALL PRIVILEGES ON TABLE public.public_seller_profiles FROM PUBLIC, anon, authenticated, service_role;
  END IF;
  IF to_regclass('public.public_collection_hubs') IS NOT NULL THEN
    REVOKE ALL PRIVILEGES ON TABLE public.public_collection_hubs FROM PUBLIC, anon, authenticated, service_role;
  END IF;
END;
$$;

DROP VIEW IF EXISTS public.public_seller_profiles;
DROP VIEW IF EXISTS public.public_collection_hubs;

-- 1b. Restore pre-00017 (migration 00012) knowledge_read policy for symmetric rollback
DROP POLICY IF EXISTS knowledge_read ON public.knowledge_articles;
CREATE POLICY knowledge_read ON public.knowledge_articles
  FOR SELECT USING (
    public.is_admin()
    OR (status = 'published' AND is_confidential_internal = FALSE)
  );

-- 2. Explicitly revoke ALL column-level AND table-level privileges introduced by 00017,
--    then restore PLAZ Staging's exact pre-00017 Dxtm ACL (TRUNCATE, REFERENCES, TRIGGER, MAINTAIN).
DO $$
DECLARE
  v_tbl     TEXT;
  v_col     TEXT;
  v_is_pg17 BOOLEAN := current_setting('server_version_num')::INT >= 170000;
  v_tables  TEXT[] := ARRAY[
    'ai_decision_logs','audit_logs','awarded_verification_badges','background_jobs',
    'cart_items','carts','collection_hubs','complaints','customer_addresses',
    'customer_disclosures','customers','delivery_assignments','delivery_partners',
    'financial_ledger_entries','hub_inventory','idempotency_keys','inventory',
    'knowledge_acknowledgements','knowledge_articles','lab_reports',
    'legacy_storage_inventory','logistics_rate_rules','logistics_shipments',
    'maker_checker_approvals','notifications','offer_capacity_reservations',
    'offer_events','offer_pack_variants','offer_recurring_schedules',
    'order_evidence','order_fulfilment_groups','order_items','orders','payments',
    'platform_fees','product_active_tags','product_batches','product_categories',
    'product_images','product_recalls','product_tag_applications',
    'product_tag_definitions','product_tag_events','products','quality_inspections',
    'recall_affected_items','refunds','replacement_offers','reviews',
    'seller_acceptance_reminders','seller_agreements','seller_commissions',
    'seller_documents','seller_facilities','seller_media','seller_product_offers',
    'seller_settlements','seller_verifications','sellers','subscription_orders',
    'subscription_plans','subscriptions','system_settings','user_roles','users',
    'verification_badges'
  ];
BEGIN
  FOREACH v_tbl IN ARRAY v_tables
  LOOP
    -- 2a. Revoke every column-level privilege explicitly (removes all 163 anon column grants)
    FOR v_col IN
      SELECT column_name
        FROM information_schema.columns
       WHERE table_schema = 'public' AND table_name = v_tbl
    LOOP
      EXECUTE format(
        'REVOKE ALL PRIVILEGES (%I) ON TABLE public.%I FROM PUBLIC, anon, authenticated, service_role',
        v_col, v_tbl
      );
    END LOOP;

    -- 2b. Revoke every table-level privilege
    EXECUTE format(
      'REVOKE ALL PRIVILEGES ON TABLE public.%I FROM PUBLIC, anon, authenticated, service_role',
      v_tbl
    );

    -- 2c. Restore PLAZ Staging pre-00017 Dxtm grants ONLY (NOT universal!)
    IF v_is_pg17 THEN
      EXECUTE format(
        'GRANT TRUNCATE, REFERENCES, TRIGGER, MAINTAIN ON TABLE public.%I TO anon, authenticated, service_role',
        v_tbl
      );
    ELSE
      EXECUTE format(
        'GRANT TRUNCATE, REFERENCES, TRIGGER ON TABLE public.%I TO anon, authenticated, service_role',
        v_tbl
      );
    END IF;
  END LOOP;
END;
$$;

-- 3. Post-rollback verification: direct pg_class.relacl baseline + effective privileges
--    across all 66 tables & 3 API roles, plus cleared attacl, PUBLIC, inheritance & views.
DO $$
DECLARE
  v_is_pg17      BOOLEAN := current_setting('server_version_num')::INT >= 170000;
  v_exp_relacl   TEXT[];
  v_total        INT;
  v_bad_relacl   INT;
  v_bad_sig      INT;
  v_pub_left     INT;
  v_dml_left     INT;
  v_col_left     INT;
  v_bad_inherit  INT;
  v_views        INT;
  v_srs_owner    TEXT;
  v_srs_select   BOOLEAN;
BEGIN
  IF v_is_pg17 THEN
    v_exp_relacl := ARRAY[
      'anon=Dxtm/postgres',
      'authenticated=Dxtm/postgres',
      'postgres=arwdDxtm/postgres',
      'service_role=Dxtm/postgres'
    ];
  ELSE
    v_exp_relacl := ARRAY[
      'anon=Dxt/postgres',
      'authenticated=Dxt/postgres',
      'postgres=arwdDxt/postgres',
      'service_role=Dxt/postgres'
    ];
  END IF;

  SELECT COUNT(*) INTO v_total
    FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys';
  IF v_total <> 66 THEN
    RAISE EXCEPTION 'ROLLBACK FAIL: expected 66 PLAZ tables, found %.', v_total;
  END IF;

  -- 3a. Verify DIRECT pg_class.relacl entries match the documented Staging baseline
  --     (order-independent sorted array comparison; catches extra grantees, wrong grantor,
  --      missing entries, grant options, and unexpected privilege bits).
  SELECT COUNT(*) INTO v_bad_relacl
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND (
       c.relacl IS NULL
       OR COALESCE(
            (SELECT array_agg(e ORDER BY e) FROM unnest(c.relacl::TEXT[]) AS e),
            ARRAY[]::TEXT[]
          ) <> v_exp_relacl
     );

  -- 3b. Verify effective privileges match exact pre-00017 Staging signature per (table, role): NO arwd, YES Dxt(m)
  SELECT COUNT(*) INTO v_bad_sig
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND (
       has_table_privilege(r.role_name, c.oid, 'SELECT')
       OR has_table_privilege(r.role_name, c.oid, 'INSERT')
       OR has_table_privilege(r.role_name, c.oid, 'UPDATE')
       OR has_table_privilege(r.role_name, c.oid, 'DELETE')
       OR NOT has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
       OR NOT has_table_privilege(r.role_name, c.oid, 'REFERENCES')
       OR NOT has_table_privilege(r.role_name, c.oid, 'TRIGGER')
       OR (v_is_pg17 AND NOT has_table_privilege(r.role_name, c.oid, 'MAINTAIN'))
     );

  -- 3c. Verify ZERO PUBLIC grants remain in pg_class.relacl
  SELECT COUNT(*) INTO v_pub_left
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.grantee = 0;

  -- 3d. Verify ZERO effective DML grants remain for API roles (covers role-membership inheritance too)
  SELECT COUNT(*) INTO v_dml_left
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND (
       has_table_privilege(r.role_name, c.oid, 'SELECT')
       OR has_table_privilege(r.role_name, c.oid, 'INSERT')
       OR has_table_privilege(r.role_name, c.oid, 'UPDATE')
       OR has_table_privilege(r.role_name, c.oid, 'DELETE')
     );

  -- 3e. Verify ALL column-level ACLs in pg_attribute.attacl are cleared (includes PUBLIC)
  SELECT COUNT(*) INTO v_col_left
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL;

  -- 3f. Verify NO unexpected API role-membership escalation edges exist
  SELECT COUNT(*) INTO v_bad_inherit
    FROM pg_auth_members m
    JOIN pg_roles grp ON grp.oid = m.roleid
    JOIN pg_roles mem ON mem.oid = m.member
   WHERE (mem.rolname = 'anon' AND grp.rolname IN ('authenticated', 'service_role', 'postgres'))
      OR (mem.rolname = 'authenticated' AND grp.rolname IN ('service_role', 'postgres'))
      OR (mem.rolname = 'service_role' AND grp.rolname = 'postgres');

  -- 3g. Verify both 00017 public views are dropped
  SELECT COUNT(*) INTO v_views
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relname IN ('public_seller_profiles', 'public_collection_hubs');

  -- 3h. Verify public.spatial_ref_sys remains excluded/untouched
  SELECT pg_get_userbyid(c.relowner), has_table_privilege('anon', c.oid, 'SELECT')
    INTO v_srs_owner, v_srs_select
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'spatial_ref_sys';

  IF v_bad_relacl <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % tables do not match exact direct pg_class.relacl Staging baseline.', v_bad_relacl; END IF;
  IF v_bad_sig <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % table-role pairs do not match exact pre-00017 Staging Dxtm effective ACL.', v_bad_sig; END IF;
  IF v_pub_left <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % PUBLIC grants remain in pg_class.relacl.', v_pub_left; END IF;
  IF v_dml_left <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % table-role effective DML grants remain.', v_dml_left; END IF;
  IF v_col_left <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % column-level ACLs remain in pg_attribute.attacl.', v_col_left; END IF;
  IF v_bad_inherit <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % unexpected API role-membership inheritance edges detected.', v_bad_inherit; END IF;
  IF v_views <> 0 THEN RAISE EXCEPTION 'ROLLBACK FAIL: % views from 00017 still exist.', v_views; END IF;
  IF v_srs_owner IS NOT NULL AND (v_srs_owner <> 'supabase_admin' OR NOT v_srs_select) THEN
    RAISE EXCEPTION 'ROLLBACK FAIL: unexpected spatial_ref_sys state (owner=%, anon_select=%).', v_srs_owner, v_srs_select;
  END IF;

  RAISE NOTICE 'PASS [00017 Staging Rollback]: direct pg_class.relacl baseline & effective Dxtm ACL verified on all 66 tables x 3 API roles, 0 attacl entries, 0 DML grants, 0 PUBLIC grants, 0 role-membership escalations, both 00017 views dropped, knowledge_read restored to 00012, spatial_ref_sys untouched.';
END;
$$;

COMMIT;

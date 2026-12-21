-- =============================================================================
-- PLAZ Migration 00016: Low-Risk Security Hardening & Hot-Path FK Indexes
-- Version: 00016 (additive — zero edits to migrations 00001-00015)
-- Status:  PROPOSED FOR REVIEW — DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL
--
-- Scope:
--   1. Lock search_path = public on 3 mutable trigger functions
--      (guard_wallet_setting, prevent_immutable_mutation, set_updated_at).
--   2. Revoke EXECUTE from PUBLIC, anon, authenticated on Supabase default
--      event-trigger function public.rls_auto_enable() (event trigger
--      `ensure_rls` continues to execute as owner `postgres`).
--   3. Attempt safe revocation of INSERT/UPDATE/DELETE/TRUNCATE on
--      public.spatial_ref_sys from anon & authenticated while preserving SELECT,
--      with explicit post-execution verification (reports UNRESOLVED if owned
--      by supabase_admin).
--   4. Add 8 non-redundant hot-path FK indexes (dropped redundant
--      idx_logistics_shipments_order & idx_offer_reservations_expiry after
--      live pg_indexes inspection).
--
-- Intentionally NOT included in 00016:
--   - Does NOT revoke anon EXECUTE on the 8 helper functions from 00007
--     (all 130 policies currently default to roles={public}).
--   - Does NOT rewrite the 130 RLS policies or 16 auth_rls_initplan policies.
--   - Keeps citext relocation optional & separate (commented below).
--
-- Locking Note:
--   CREATE INDEX takes a SHARE lock (blocks writes during build). On empty or
--   staging tables this completes instantaneously. For populated production
--   tables, run each CREATE INDEX CONCURRENTLY outside a transaction block.
--
-- Note on Migration Tracking:
--   Track via `supabase/migrations/00016_security_hardening_and_indexes.sql`
--   (and Supabase CLI `supabase_migrations.schema_migrations` when using CLI).
--   No manual INSERT into `supabase_migrations` is performed here so
--   `bootstrap_all.sql` remains portable across SQL Editor and vanilla Postgres.
-- =============================================================================

-- 1. Lock search_path on 3 mutable trigger functions (all verified: owner=postgres,
--    SECURITY INVOKER, proconfig=NULL, zero unqualified table/fn references)
ALTER FUNCTION public.guard_wallet_setting() SET search_path = public;
ALTER FUNCTION public.prevent_immutable_mutation() SET search_path = public;
ALTER FUNCTION public.set_updated_at() SET search_path = public;

-- 2. Revoke direct API execution of Supabase default event-trigger function
--    (live ACL verified: proacl=NULL -> default PUBLIC; event trigger `ensure_rls`
--    on ddl_command_end still runs as owner `postgres`!)
REVOKE EXECUTE ON FUNCTION public.rls_auto_enable() FROM PUBLIC, anon, authenticated;

-- 3. Optional separate step (NOT executed by default): relocate citext to extensions
--    Requires verifying `extensions` is present in database/session search_path.
-- ALTER EXTENSION citext SET SCHEMA extensions;

-- 4. Attempt safe write revocation on public.spatial_ref_sys (PRESERVES SELECT)
--    Live ACL verified: owner=supabase_admin; anon/authenticated hold explicit
--    arwdDxtm grants granted by supabase_admin. If postgres lacks grant-option,
--    explicit post-check raises a clear NOTICE marking it UNRESOLVED.
DO $$
DECLARE
  v_anon_write BOOLEAN;
  v_auth_write BOOLEAN;
  v_anon_read  BOOLEAN;
BEGIN
  BEGIN
    REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON TABLE public.spatial_ref_sys FROM anon, authenticated;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'UNRESOLVED [spatial_ref_sys]: insufficient_privilege to revoke write grants (owner is supabase_admin).';
  END;

  v_anon_read := has_table_privilege('anon', 'public.spatial_ref_sys', 'SELECT');
  v_anon_write :=
    has_table_privilege('anon', 'public.spatial_ref_sys', 'INSERT')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'UPDATE')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'DELETE')
    OR has_table_privilege('anon', 'public.spatial_ref_sys', 'TRUNCATE');
  v_auth_write :=
    has_table_privilege('authenticated', 'public.spatial_ref_sys', 'INSERT')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'UPDATE')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'DELETE')
    OR has_table_privilege('authenticated', 'public.spatial_ref_sys', 'TRUNCATE');

  IF NOT v_anon_read THEN
    RAISE EXCEPTION 'FAIL [spatial_ref_sys]: SELECT privilege unexpectedly lost for anon.';
  END IF;

  IF v_anon_write OR v_auth_write THEN
    RAISE NOTICE 'UNRESOLVED [spatial_ref_sys]: write privileges remain (anon_write=%, auth_write=%). Must be remediated as supabase_admin OR avoided on fresh Production by pre-enabling postgis in schema extensions BEFORE bootstrap_all.sql.', v_anon_write, v_auth_write;
  ELSE
    RAISE NOTICE 'PASS [spatial_ref_sys]: write privileges revoked for anon/authenticated while SELECT preserved.';
  END IF;
END;
$$;

-- 5. Eight non-redundant hot-path FK & RLS indexes (verified against live pg_indexes)
--    Dropped redundant candidates:
--      - idx_logistics_shipments_order (already exists on logistics_shipments(order_id))
--      - idx_offer_reservations_expiry (covered by idx_reservations_offer_status + partial idx_reservations_expires)
CREATE INDEX IF NOT EXISTS idx_order_items_order_seller
  ON public.order_items(order_id, seller_id);

CREATE INDEX IF NOT EXISTS idx_order_items_product
  ON public.order_items(product_id);

CREATE INDEX IF NOT EXISTS idx_orders_customer_created
  ON public.orders(customer_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_delivery_assignments_active_lookup
  ON public.delivery_assignments(shipment_id, delivery_partner_id, status);

CREATE INDEX IF NOT EXISTS idx_seller_docs_scope_status
  ON public.seller_documents(seller_id, document_scope, status);

CREATE INDEX IF NOT EXISTS idx_lab_reports_product_batch
  ON public.lab_reports(product_id, batch_id, status);

CREATE INDEX IF NOT EXISTS idx_order_evidence_shipment
  ON public.order_evidence(shipment_id)
  WHERE shipment_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_order_evidence_complaint
  ON public.order_evidence(complaint_id)
  WHERE complaint_id IS NOT NULL;

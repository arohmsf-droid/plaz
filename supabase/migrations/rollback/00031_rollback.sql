-- =============================================================================
-- PLAZ Rollback Script for Migration 00031 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops order revision RPCs and table; preserves orders, order_items, and audit_logs.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.is_order_payment_allowed(UUID);
DROP FUNCTION IF EXISTS public.customer_respond_order_revision(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.build_order_revision_if_ready(UUID);
DROP POLICY IF EXISTS order_revisions_read ON public.order_revisions;
DROP TABLE IF EXISTS public.order_revisions;

DO $$
BEGIN
  IF to_regclass('public.order_revisions') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00031]: order_revisions still exists.';
  END IF;
  RAISE NOTICE 'PASS [00031 rollback]: order revision RPCs and table dropped; orders and audit_logs preserved.';
END;
$$;

COMMIT;

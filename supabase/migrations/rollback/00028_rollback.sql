-- =============================================================================
-- PLAZ Rollback Script for Migration 00028 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Removes the atomic review_product() RPC and approved-state consistency constraint.
-- Audit log entries already written remain untouched (immutable audit history).
-- =============================================================================

BEGIN;

ALTER TABLE public.products
  DROP CONSTRAINT IF EXISTS chk_products_approved_state_consistency;

DROP FUNCTION IF EXISTS public.review_product(UUID, TEXT, TEXT);

DO $$
BEGIN
  IF to_regprocedure('public.review_product(uuid,text,text)') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00028]: review_product still exists.';
  END IF;
  RAISE NOTICE 'PASS [00028 rollback]: review_product RPC and consistency constraint removed; audit_logs preserved.';
END;
$$;

COMMIT;

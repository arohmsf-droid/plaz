-- =============================================================================
-- PLAZ Rollback 00035: Payment Lifecycle & Operational Controls (Batch F3)
-- Drops the two Batch F3 RPCs; preserves payments, reconciliation_exceptions,
-- and audit_logs rows intact.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.admin_resolve_reconciliation_exception(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.expire_stale_payment_attempts(UUID);

DO $$
BEGIN
  IF to_regprocedure('public.expire_stale_payment_attempts(uuid)') IS NOT NULL
     OR to_regprocedure('public.admin_resolve_reconciliation_exception(uuid,text,text)') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00035 rollback]: Batch F3 RPCs still exist.';
  END IF;
  RAISE NOTICE 'PASS [00035 rollback]: Batch F3 RPCs removed cleanly.';
END;
$$;

COMMIT;

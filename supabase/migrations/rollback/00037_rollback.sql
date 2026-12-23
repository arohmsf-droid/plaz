-- =============================================================================
-- PLAZ Rollback 00037: Refund & Settlement Financial Controls (Batch F5)
-- Drops the three Batch F5 RPCs cleanly; preserves all financial data.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.verify_seller_settlement_integrity(UUID);
DROP FUNCTION IF EXISTS public.verify_gateway_gross_to_net(UUID, NUMERIC);
DROP FUNCTION IF EXISTS public.reconcile_refund_batch(TEXT, TEXT, JSONB, INTEGER);

DO $$
BEGIN
  IF to_regprocedure('public.reconcile_refund_batch(text,text,jsonb,integer)') IS NOT NULL
     OR to_regprocedure('public.verify_gateway_gross_to_net(uuid,numeric)') IS NOT NULL
     OR to_regprocedure('public.verify_seller_settlement_integrity(uuid)') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00037 rollback]: Batch F5 RPCs still exist.';
  END IF;
  RAISE NOTICE 'PASS [00037 rollback]: Batch F5 RPCs removed cleanly.';
END;
$$;

COMMIT;

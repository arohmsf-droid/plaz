-- =============================================================================
-- PLAZ Rollback Script for Migration 00030 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops seller fulfilment RPCs and additive order_items acceptance columns.
-- Preserves existing orders, order_items financials, notifications, and audit_logs.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.admin_resolve_fulfilment_exception(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.seller_respond_fulfilment_group(UUID, TEXT, TEXT, JSONB);

ALTER TABLE public.order_items
  DROP CONSTRAINT IF EXISTS chk_order_items_accepted_qty_bounds,
  DROP COLUMN IF EXISTS rejection_reason,
  DROP COLUMN IF EXISTS rejected_quantity,
  DROP COLUMN IF EXISTS accepted_quantity;

DO $$
BEGIN
  IF to_regprocedure('public.seller_respond_fulfilment_group(uuid,text,text,jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00030]: seller_respond_fulfilment_group still exists.';
  END IF;
  RAISE NOTICE 'PASS [00030 rollback]: fulfilment RPCs and additive columns removed; orders and audit_logs preserved.';
END;
$$;

COMMIT;

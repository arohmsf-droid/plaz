-- =============================================================================
-- PLAZ Rollback 00042: Drop inventory_movements, batch RPCs & reserved guard
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.get_available_product_batches(UUID);
DROP FUNCTION IF EXISTS public.seller_upsert_product_batch(UUID, TEXT, INTEGER, INTEGER, DATE, DATE, DATE, INTEGER, TIMESTAMPTZ);
DROP FUNCTION IF EXISTS public.seller_adjust_inventory(UUID, TEXT, INTEGER, INTEGER, TEXT);

DROP TRIGGER IF EXISTS trg_inventory_guard_reserved ON public.inventory;
DROP FUNCTION IF EXISTS public.guard_inventory_reserved_quantity();

DROP TABLE IF EXISTS public.inventory_movements;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00042_rollback]: inventory movements, atomic adjustment RPCs, and batch RPCs removed.';
END;
$$;

COMMIT;

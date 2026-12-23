-- =============================================================================
-- PLAZ Rollback Script for Migration 00032 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops custody RPCs and shipment_custody_events; preserves shipments & audit_logs.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.advance_shipment_status(UUID, public.shipment_status, INTEGER, INTEGER, TEXT, UUID);
DROP FUNCTION IF EXISTS public.admin_assign_delivery_partner(UUID, UUID, public.delivery_assignment_type, UUID, TEXT);
DROP FUNCTION IF EXISTS public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT);
DROP POLICY IF EXISTS custody_events_read ON public.shipment_custody_events;
DROP TABLE IF EXISTS public.shipment_custody_events;

DO $$
BEGIN
  IF to_regclass('public.shipment_custody_events') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00032]: shipment_custody_events still exists.';
  END IF;
  RAISE NOTICE 'PASS [00032 rollback]: custody RPCs and ledger removed; shipments and audit_logs preserved.';
END;
$$;

COMMIT;

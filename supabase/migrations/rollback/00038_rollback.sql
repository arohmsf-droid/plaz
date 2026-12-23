-- =============================================================================
-- PLAZ Rollback 00038: Revert Defense-in-Depth Grant Hardening (Batch F8B.8)
-- Restores exact pre-00038 privileges on validate_payment_revision_binding()
-- and public.seller_settlements.
-- =============================================================================

BEGIN;

GRANT EXECUTE ON FUNCTION public.validate_payment_revision_binding() TO PUBLIC, anon, authenticated;
GRANT INSERT, UPDATE ON TABLE public.seller_settlements TO authenticated;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00038_rollback]: pre-00038 privileges restored.';
END;
$$;

COMMIT;

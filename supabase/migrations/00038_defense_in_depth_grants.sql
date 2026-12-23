-- =============================================================================
-- PLAZ Migration 00038: Defense-in-Depth Grant Hardening (Batch F8B.8)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Remediates proven-safe LOW findings from F8B.7 without altering business
-- permissions, RLS policies, or breaking anonymous storefront queries:
--   1. LOW-01: Revoke direct EXECUTE on trigger function
--      public.validate_payment_revision_binding() from PUBLIC, anon,
--      and authenticated (trigger execution unaffected).
--   2. LOW-03: Revoke direct INSERT, UPDATE, DELETE on public.seller_settlements
--      from authenticated (all settlement writes route through SECURITY DEFINER
--      RPCs / service_role; SELECT remains gated by seller_settlements_read RLS).
--
-- Explicitly unchanged (documented in PLAZ_F8B8_SECURITY_HARDENING_REPORT.md):
--   - LOW-02: RLS helper predicates remain callable by anon (return false/NULL;
--     required so anon storefront queries referencing products_read_active_or_owner
--     do not fail with 42501).
--   - LOW-04: public.user_roles remains strictly gated by is_super_admin() in
--     both USING and WITH CHECK (preserves super_admin management workflows).
-- =============================================================================

BEGIN;

-- 1. LOW-01: Trigger function is internal-only
REVOKE ALL ON FUNCTION public.validate_payment_revision_binding() FROM PUBLIC, anon, authenticated;

-- 2. LOW-03: Direct DML revoked from authenticated (RPCs & service_role only)
REVOKE INSERT, UPDATE, DELETE ON TABLE public.seller_settlements FROM authenticated;

DO $$
BEGIN
  IF has_function_privilege('anon', 'public.validate_payment_revision_binding()'::regprocedure, 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.validate_payment_revision_binding()'::regprocedure, 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL [00038]: validate_payment_revision_binding() still executable by anon/authenticated.';
  END IF;

  IF has_table_privilege('authenticated', 'public.seller_settlements'::regclass, 'INSERT')
     OR has_table_privilege('authenticated', 'public.seller_settlements'::regclass, 'UPDATE')
     OR has_table_privilege('authenticated', 'public.seller_settlements'::regclass, 'DELETE') THEN
    RAISE EXCEPTION 'FAIL [00038]: seller_settlements direct DML still granted to authenticated.';
  END IF;

  IF NOT has_table_privilege('authenticated', 'public.seller_settlements'::regclass, 'SELECT') THEN
    RAISE EXCEPTION 'FAIL [00038]: seller_settlements SELECT unexpectedly revoked from authenticated.';
  END IF;

  RAISE NOTICE 'PASS [00038]: LOW-01 trigger EXECUTE and LOW-03 seller_settlements DML hardened.';
END;
$$;

COMMIT;

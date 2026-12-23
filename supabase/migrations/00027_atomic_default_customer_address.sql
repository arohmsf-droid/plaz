-- =============================================================================
-- PLAZ Migration 00027: Atomic Default Customer Address Switch RPC
-- Proposed locally for review ONLY — NOT applied to Staging or Production.
--
-- Why SECURITY INVOKER (no SECURITY DEFINER):
--   Runs with the caller's privileges so existing RLS policies on
--   public.customer_addresses (customer_addresses_own_or_admin) remain 100%
--   enforced. Ownership is derived strictly from public.current_customer_id()
--   (which reads auth.uid()); no browser-supplied customer_id is accepted.
--
-- Concurrency & atomicity:
--   1. Acquires a transaction-scoped advisory lock keyed to customer_id so
--      concurrent default-switch calls for the same customer serialize cleanly
--      without deadlocks or blocking other customers.
--   2. Validates target row ownership FOR UPDATE inside the same transaction.
--   3. Clears any previous default and sets the new default atomically while
--      preserving the partial unique index uq_customer_default_address.
--   4. Any error rolls back both UPDATEs, leaving the prior default intact.
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.set_default_customer_address(
  p_address_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer_id UUID;
  v_target_id   UUID;
BEGIN
  IF p_address_id IS NULL THEN
    RAISE EXCEPTION 'Address ID is required.'
      USING ERRCODE = '22004';
  END IF;

  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated customer profile not found.'
      USING ERRCODE = '42501';
  END IF;

  -- Serialize concurrent default-address switches for this customer only
  PERFORM pg_advisory_xact_lock(
    hashtextextended('plaz_default_addr:' || v_customer_id::TEXT, 0)
  );

  -- Lock & validate target address belongs strictly to authenticated customer
  SELECT id INTO v_target_id
    FROM public.customer_addresses
   WHERE id = p_address_id
     AND customer_id = v_customer_id
   FOR UPDATE;

  IF v_target_id IS NULL THEN
    RAISE EXCEPTION 'Address not found or access denied.'
      USING ERRCODE = 'P0002';
  END IF;

  -- Clear any previous default for this customer
  UPDATE public.customer_addresses
     SET is_default = FALSE
   WHERE customer_id = v_customer_id
     AND is_default = TRUE
     AND id <> p_address_id;

  -- Set the selected address as default
  UPDATE public.customer_addresses
     SET is_default = TRUE
   WHERE id = p_address_id
     AND customer_id = v_customer_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'address_id', p_address_id,
    'customer_id', v_customer_id,
    'is_default', TRUE
  );
END;
$$;

REVOKE ALL ON FUNCTION public.set_default_customer_address(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.set_default_customer_address(UUID) TO authenticated;

DO $$
BEGIN
  IF to_regprocedure('public.set_default_customer_address(uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00027]: set_default_customer_address missing.';
  END IF;
  RAISE NOTICE 'PASS [00027]: atomic SECURITY INVOKER set_default_customer_address RPC created and locked to authenticated.';
END;
$$;

COMMIT;

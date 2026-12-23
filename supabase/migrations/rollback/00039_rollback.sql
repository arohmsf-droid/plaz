-- =============================================================================
-- PLAZ Rollback 00039: Revert Hub PIN-Code Serviceability (Batch F11.6)
-- Removes ONLY objects introduced by 00039. Leaves collection_hubs,
-- logistics_rate_rules, and migrations 00001–00038 untouched.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.check_pin_serviceability(TEXT, TEXT, BOOLEAN);
DROP FUNCTION IF EXISTS public.get_serviceable_hubs(TEXT, public.hub_type, BOOLEAN);
DROP FUNCTION IF EXISTS public.admin_upsert_hub_postal_code(UUID, TEXT, BOOLEAN, TEXT);
DROP TABLE IF EXISTS public.hub_serviceable_postal_codes;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00039_rollback]: F11.6 hub serviceability objects removed.';
END;
$$;

COMMIT;

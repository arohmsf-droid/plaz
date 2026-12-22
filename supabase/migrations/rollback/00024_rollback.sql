-- =============================================================================
-- PLAZ Rollback Script for Migration 00024 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Refuses to delete PLAZ_ORGANIC_VERIFIED if any badge awards reference it.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM public.awarded_verification_badges a
      JOIN public.verification_badges b ON b.id = a.badge_id
     WHERE b.code = 'PLAZ_ORGANIC_VERIFIED'
  ) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00024]: awarded badges reference PLAZ_ORGANIC_VERIFIED.';
  END IF;
END;
$$;

DELETE FROM public.verification_badges WHERE code = 'PLAZ_ORGANIC_VERIFIED';

UPDATE public.verification_badges
   SET regulatory_only_if_fssai_category = FALSE
 WHERE code = 'PLAZ_LAB_VERIFIED';

DROP INDEX IF EXISTS uq_seller_commissions_code;
ALTER TABLE public.seller_commissions DROP COLUMN IF EXISTS code;

COMMIT;

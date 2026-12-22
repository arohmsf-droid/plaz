-- =============================================================================
-- PLAZ Migration 00024: Seed Integrity, Badge Eligibility & Final Assertions
-- Locked Founder Decision #3:
--   - PLAZ_LAB_VERIFIED: product-specific, regulatory_only_if_fssai_category = TRUE
--     so Fruits & Vegetables qualify via lab report WITHOUT an unnecessary FSSAI doc!
--   - PLAZ_ORGANIC_VERIFIED: separate badge requiring organic_certificate with
--     certification_scope (lab report alone NEVER establishes organic status).
-- Fixes: C-28, M-18, H-34
-- Zero edits to 00001-00023. Transactional & idempotent.
-- =============================================================================

BEGIN;

-- Stable business key on seller_commissions for idempotent seed.sql
ALTER TABLE public.seller_commissions ADD COLUMN IF NOT EXISTS code TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS uq_seller_commissions_code
  ON public.seller_commissions(code) WHERE code IS NOT NULL;

-- Backfill codes ONLY on untouched legacy seed names (never overwrites custom admin rules)
UPDATE public.seller_commissions SET code = 'LAUNCH_FRUITS_VEG_4PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Fruits & Vegetables (4%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_DAIRY_5PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Dairy (5%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_MEAT_6PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Meat (6%)';
UPDATE public.seller_commissions SET code = 'LAUNCH_SNACKS_8PCT'
 WHERE code IS NULL AND name = 'Launch Baseline: Snacks (8%)';

-- Align PLAZ_LAB_VERIFIED idempotently (works on fresh DB before seed.sql AND upgrade DB after seed.sql)
-- Fruits & Vegetables qualify via lab report without FSSAI (regulatory_only_if_fssai_category = TRUE).
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES (
  'PLAZ_LAB_VERIFIED',
  'Lab Evidence Verified',
  'lab_testing',
  'Product-specific badge backed by an approved accredited laboratory report covering defined safety/quality parameters. FSSAI documentation is required only for FSSAI-regulated categories; Fruits and Vegetables qualify via valid product lab reports. Does NOT establish organic status.',
  'flask-conical',
  TRUE, TRUE, FALSE,
  FALSE, TRUE, 180
)
ON CONFLICT (code) DO UPDATE SET
  regulatory_only_if_fssai_category = TRUE,
  requires_organic_certificate = FALSE,
  requires_lab_report = TRUE,
  description = EXCLUDED.description,
  is_active = TRUE;

-- Ensure separate PLAZ_ORGANIC_VERIFIED badge exists (strictly requires organic_certificate!)
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES (
  'PLAZ_ORGANIC_VERIFIED',
  'Organic Certified',
  'supplier_traceability',
  'Separate product-specific badge backed by an approved, valid organic certificate covering the product/facility scope. Laboratory testing alone does NOT certify organic status.',
  'leaf',
  FALSE, FALSE, FALSE,
  TRUE, FALSE, 180
)
ON CONFLICT (code) DO UPDATE SET
  requires_regulatory_document = FALSE,
  requires_lab_report = FALSE,
  requires_organic_certificate = TRUE,
  is_active = TRUE;

-- Ensure initial Fruit & Vegetable category description reflects Decision #3 accurately
UPDATE public.product_categories
   SET description = 'Farm-sourced fresh produce eligible for product-specific laboratory and separate organic verification (FSSAI not required where exempt).'
 WHERE slug = 'fruits-and-vegetables';

-- Final database foundation self-verification assertions
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.verification_badges
     WHERE code = 'PLAZ_LAB_VERIFIED' AND regulatory_only_if_fssai_category = TRUE AND requires_organic_certificate = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL [00024]: PLAZ_LAB_VERIFIED must use category-aware FSSAI and remain separate from organic.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.verification_badges
     WHERE code = 'PLAZ_ORGANIC_VERIFIED' AND requires_organic_certificate = TRUE AND requires_lab_report = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL [00024]: PLAZ_ORGANIC_VERIFIED must strictly require organic_certificate.';
  END IF;

  IF to_regprocedure('public.calculate_delivery_quote(public.delivery_scope,uuid,numeric,numeric,numeric,numeric,numeric,boolean)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: calculate_delivery_quote missing.';
  END IF;

  IF to_regprocedure('public.process_payment_capture(text,text,text,bigint,text,text,jsonb,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: process_payment_capture missing.';
  END IF;

  IF to_regprocedure('public.generate_seller_settlement(uuid,date,date,uuid,numeric,numeric,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: generate_seller_settlement missing.';
  END IF;

  IF to_regprocedure('public.resolve_held_settlement(uuid,text,text,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: resolve_held_settlement missing.';
  END IF;

  IF to_regprocedure('public.claim_background_jobs(text,integer,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00024]: claim_background_jobs missing.';
  END IF;

  RAISE NOTICE 'PASS [00024]: seed idempotency keys, category-aware lab verification, separate organic verification, and foundation RPC inventory verified.';
END;
$$;

COMMIT;

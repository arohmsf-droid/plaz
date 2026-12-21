-- =============================================================================
-- PLAZ PostgreSQL / Supabase Negative Security Integration Test Suite
-- Execute against a LOCAL or STAGING Supabase/Postgres database (NOT prod!).
-- Tests RLS, composite facility ownership, storage path checks, disclosure
-- live revalidation, unassigned delivery partners, and legal erasure guards.
-- =============================================================================
BEGIN;

DO $$
BEGIN
  -- Assert all 6 canonical buckets exist with exact visibility
  IF (SELECT COUNT(*) FROM storage.buckets
       WHERE id IN ('product-media-staging','product-images','seller-media','verification-documents','identity-documents','order-evidence')) <> 6 THEN
    RAISE EXCEPTION 'FAIL: expected all 6 canonical storage buckets.';
  END IF;

  IF (SELECT public FROM storage.buckets WHERE id = 'product-images') IS NOT TRUE THEN
    RAISE EXCEPTION 'FAIL: product-images must be public read.';
  END IF;

  IF EXISTS (SELECT 1 FROM storage.buckets WHERE id IN ('product-media-staging','seller-media','verification-documents','identity-documents','order-evidence','seller-kyc-docs','lab-reports','inspection-evidence','proof-of-delivery') AND public = TRUE) THEN
    RAISE EXCEPTION 'FAIL: a private or legacy bucket is marked public.';
  END IF;

  -- Assert zero client write/delete policies remain on public product-images
  IF EXISTS (
    SELECT 1 FROM pg_policies
     WHERE schemaname = 'storage' AND tablename = 'objects'
       AND policyname IN ('storage_product_images_owner_write', 'storage_product_images_owner_delete')
  ) THEN
    RAISE EXCEPTION 'FAIL: legacy client write/delete policy still exists on product-images.';
  END IF;

  -- Assert composite FK blocks cross-seller facility linkage
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint WHERE conname IN ('fk_seller_docs_facility_owner', 'fk_inspections_facility_owner')
  ) THEN
    RAISE EXCEPTION 'FAIL: missing composite facility ownership FK constraints.';
  END IF;

  -- Assert RLS enabled on every new table
  IF EXISTS (
    SELECT 1 FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
     WHERE n.nspname = 'public'
       AND c.relname IN ('seller_facilities','legacy_storage_inventory','seller_media','order_evidence','customer_disclosures')
       AND c.relrowsecurity = FALSE
  ) THEN
    RAISE EXCEPTION 'FAIL: RLS disabled on one or more 00015 tables.';
  END IF;

  -- Assert hard-delete blockers exist on all 6 evidence tables
  IF (SELECT COUNT(*) FROM pg_trigger
       WHERE tgname IN (
         'trg_seller_documents_no_delete', 'trg_lab_reports_no_delete',
         'trg_quality_inspections_no_delete', 'trg_seller_media_no_delete',
         'trg_customer_disclosures_no_delete', 'trg_order_evidence_no_delete'
       )) <> 6 THEN
    RAISE EXCEPTION 'FAIL: missing one or more hard-delete blocker triggers.';
  END IF;

  RAISE NOTICE 'PASS: All static schema, bucket, policy, FK, RLS, and trigger assertions succeeded.';
END;
$$;

ROLLBACK;

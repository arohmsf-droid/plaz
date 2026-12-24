-- =============================================================================
-- PLAZ Rollback 00041: Restore pre-00041 Seller KYC guard, RPC & bucket limit
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.review_seller(UUID, TEXT, TEXT);

ALTER TABLE public.seller_documents
  DROP CONSTRAINT IF EXISTS chk_seller_documents_approved_clean;

CREATE OR REPLACE FUNCTION public.guard_seller_document_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin')
    OR public.has_role('quality_inspector') OR public.has_role('verification_reviewer')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending'; NEW.scan_status := 'pending'; NEW.legal_restriction_status := 'none';
      NEW.reviewed_by := NULL; NEW.reviewed_at := NULL; NEW.rejection_reason := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      RAISE EXCEPTION 'Only authorised compliance/admin reviewers may update seller_documents.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_seller_document_columns() FROM PUBLIC, anon, authenticated;

ALTER TABLE public.sellers
  DROP COLUMN IF EXISTS legal_entity_type,
  DROP COLUMN IF EXISTS pan_masked,
  DROP COLUMN IF EXISTS pickup_address_line_1,
  DROP COLUMN IF EXISTS pickup_city,
  DROP COLUMN IF EXISTS pickup_state,
  DROP COLUMN IF EXISTS pickup_postal_code,
  DROP COLUMN IF EXISTS agreement_accepted_at,
  DROP COLUMN IF EXISTS agreement_version,
  DROP COLUMN IF EXISTS review_note;

UPDATE storage.buckets
   SET file_size_limit = 5242880
 WHERE id = 'product-media-staging';

DO $$
BEGIN
  RAISE NOTICE 'PASS [00041_rollback]: pre-00041 seller KYC guard, schema, and 5 MB bucket limit restored.';
END;
$$;

COMMIT;

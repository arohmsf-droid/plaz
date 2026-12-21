-- =============================================================================
-- PLAZ Migration 00009: Column-Level Security Guards & Badge Evidence Triggers
-- Prevents privilege escalation by non-admin owners and guarantees verification
-- badges cannot be awarded against pending/rejected/expired evidence.
-- =============================================================================

-- 1. Protect privileged columns on public.sellers
CREATE OR REPLACE FUNCTION public.guard_seller_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending';
      NEW.payout_verified := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval or payout verification fields.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_sellers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.sellers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_seller_privileged_columns();

-- 2. Protect approval columns on public.seller_documents
CREATE OR REPLACE FUNCTION public.guard_seller_document_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'pending';
      NEW.reviewed_by := NULL;
      NEW.reviewed_at := NULL;
      NEW.rejection_reason := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.reviewed_by IS DISTINCT FROM OLD.reviewed_by
         OR NEW.reviewed_at IS DISTINCT FROM OLD.reviewed_at
         OR NEW.rejection_reason IS DISTINCT FROM OLD.rejection_reason THEN
        RAISE EXCEPTION 'Only compliance/admin reviewers may modify document verification status.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_seller_documents_guard_privileged
  BEFORE INSERT OR UPDATE ON public.seller_documents
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_seller_document_columns();

-- 3. Protect approval & organic claim columns on public.products
CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT (
    public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector')
  ) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.approval_status := 'pending';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/admin reviewers may approve products or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_products_guard_privileged
  BEFORE INSERT OR UPDATE ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_product_privileged_columns();

-- 4. Protect status on public.customers
CREATE OR REPLACE FUNCTION public.guard_customer_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'active';
    ELSIF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
      RAISE EXCEPTION 'Only PLAZ administrators may change customer account status.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_customers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.customers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_customer_privileged_columns();

-- 5. Lock marketplace.wallet_enabled = false pending regulatory compliance review
CREATE OR REPLACE FUNCTION public.guard_wallet_setting()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF NEW.key = 'marketplace.wallet_enabled' AND NEW.value_json::TEXT <> 'false' THEN
    RAISE EXCEPTION 'Customer stored-value wallet is locked pending regulatory compliance review.';
  END IF;
  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_system_settings_wallet_lock
  BEFORE INSERT OR UPDATE ON public.system_settings
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_wallet_setting();

-- 6. Strictly validate evidence when awarding a verification badge
CREATE OR REPLACE FUNCTION public.validate_awarded_badge_evidence()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_badge public.verification_badges%ROWTYPE;
  v_doc_ok BOOLEAN := FALSE;
  v_lab_ok BOOLEAN := FALSE;
  v_insp_ok BOOLEAN := FALSE;
BEGIN
  IF NEW.status <> 'approved' THEN
    RETURN NEW;
  END IF;

  SELECT * INTO v_badge FROM public.verification_badges WHERE id = NEW.badge_id;
  IF NOT FOUND OR NOT v_badge.is_active THEN
    RAISE EXCEPTION 'Badge definition not found or inactive.';
  END IF;

  IF NEW.seller_document_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_doc_ok
      FROM public.seller_documents
     WHERE id = NEW.seller_document_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.lab_report_id IS NOT NULL THEN
    SELECT (status = 'approved' AND (expires_at IS NULL OR expires_at >= CURRENT_DATE))
      INTO v_lab_ok
      FROM public.lab_reports
     WHERE id = NEW.lab_report_id AND seller_id = NEW.seller_id;
  END IF;

  IF NEW.quality_inspection_id IS NOT NULL THEN
    SELECT (result = 'passed' AND (expires_at IS NULL OR expires_at > NOW()))
      INTO v_insp_ok
      FROM public.quality_inspections
     WHERE id = NEW.quality_inspection_id AND seller_id = NEW.seller_id;
  END IF;

  IF v_badge.requires_regulatory_document AND NOT COALESCE(v_doc_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired regulatory document.', v_badge.code;
  END IF;

  IF v_badge.requires_lab_report AND NOT COALESCE(v_lab_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires an approved, unexpired lab report.', v_badge.code;
  END IF;

  IF v_badge.requires_facility_inspection AND NOT COALESCE(v_insp_ok, FALSE) THEN
    RAISE EXCEPTION 'Badge % requires a passed, unexpired quality inspection.', v_badge.code;
  END IF;

  IF NEW.expires_at <= NOW() THEN
    RAISE EXCEPTION 'Badge expiry date must be in the future.';
  END IF;

  RETURN NEW;
END;
$$;

CREATE TRIGGER trg_awarded_badges_validate_evidence
  BEFORE INSERT OR UPDATE ON public.awarded_verification_badges
  FOR EACH ROW
  EXECUTE FUNCTION public.validate_awarded_badge_evidence();

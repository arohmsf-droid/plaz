-- =============================================================================
-- PLAZ Rollback Script for Migration 00019 (STANDALONE — NEVER IN bootstrap_all.sql)
-- WARNING: Refuses to restore NOT NULL on public.users.email if phone-only users exist.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.users WHERE email IS NULL) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00019]: phone-only users exist with email IS NULL.';
  END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_system_settings_audit ON public.system_settings;
DROP FUNCTION IF EXISTS public.log_system_settings_audit();
DROP TRIGGER IF EXISTS trg_system_settings_wallet_lock ON public.system_settings;
CREATE OR REPLACE FUNCTION public.guard_wallet_setting() RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public AS $$
BEGIN
  IF NEW.key = 'marketplace.wallet_enabled' AND NEW.value_json::TEXT <> 'false' THEN
    RAISE EXCEPTION 'Customer stored-value wallet is locked pending regulatory compliance review.';
  END IF;
  RETURN NEW;
END; $$;
CREATE TRIGGER trg_system_settings_wallet_lock BEFORE INSERT OR UPDATE ON public.system_settings FOR EACH ROW EXECUTE FUNCTION public.guard_wallet_setting();

DROP TRIGGER IF EXISTS trg_offer_variants_guard ON public.offer_pack_variants;
DROP FUNCTION IF EXISTS public.guard_offer_variant_active_reservations();
DROP TRIGGER IF EXISTS trg_seller_agreements_guard ON public.seller_agreements;
DROP FUNCTION IF EXISTS public.guard_seller_agreement_insert();
DROP TRIGGER IF EXISTS trg_complaints_guard ON public.complaints;
DROP FUNCTION IF EXISTS public.guard_complaint_columns();
DROP POLICY IF EXISTS reviews_admin_update ON public.reviews;
DROP TRIGGER IF EXISTS trg_reviews_guard ON public.reviews;
DROP FUNCTION IF EXISTS public.guard_review_columns();
DROP TRIGGER IF EXISTS trg_users_guard_privileged ON public.users;
DROP FUNCTION IF EXISTS public.guard_user_privileged_columns();
DROP TRIGGER IF EXISTS on_auth_user_updated ON auth.users;
DROP FUNCTION IF EXISTS public.handle_auth_user_updated();

ALTER TABLE public.cart_items DROP CONSTRAINT IF EXISTS uq_cart_items_product_batch;
ALTER TABLE public.cart_items ADD CONSTRAINT cart_items_cart_id_product_id_batch_id_key UNIQUE (cart_id, product_id, batch_id);

DROP INDEX IF EXISTS uq_customer_default_address;
DROP INDEX IF EXISTS uq_product_primary_image;
DROP INDEX IF EXISTS uq_subscription_orders_cycle;
DROP INDEX IF EXISTS uq_reviews_order_item;
DROP INDEX IF EXISTS uq_seller_agreements_version;
DROP INDEX IF EXISTS uq_offers_seller_product_date;

ALTER TABLE public.awarded_verification_badges DROP CONSTRAINT IF EXISTS fk_awarded_badges_product_seller;
ALTER TABLE public.product_recalls DROP CONSTRAINT IF EXISTS fk_recalls_product_seller;
ALTER TABLE public.seller_product_offers DROP CONSTRAINT IF EXISTS fk_offers_product_seller;
ALTER TABLE public.offer_recurring_schedules DROP CONSTRAINT IF EXISTS fk_recurring_product_seller;
ALTER TABLE public.lab_reports DROP CONSTRAINT IF EXISTS fk_lab_reports_product_seller;
ALTER TABLE public.product_batches DROP CONSTRAINT IF EXISTS fk_batches_product_seller;
ALTER TABLE public.inventory DROP CONSTRAINT IF EXISTS fk_inventory_product_seller;
ALTER TABLE public.product_batches DROP CONSTRAINT IF EXISTS uq_batches_id_product_seller;
ALTER TABLE public.products DROP CONSTRAINT IF EXISTS uq_products_id_seller;

-- Restore exact pre-00019 handle_new_auth_user() (from 00008_triggers_and_functions.sql:40-57)
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, phone)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
    NEW.phone
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;

-- Restore exact pre-00019 guard_seller_privileged_columns() (from 00013_final_security_fixes.sql:266-296)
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
      NEW.lifecycle_status := 'draft';
      NEW.payout_verified := FALSE;
      NEW.reliability_score := 100;
      NEW.avg_acceptance_minutes := NULL;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.status IS DISTINCT FROM OLD.status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
         OR NEW.reliability_score IS DISTINCT FROM OLD.reliability_score
         OR NEW.avg_acceptance_minutes IS DISTINCT FROM OLD.avg_acceptance_minutes
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval, lifecycle, reliability, or payout fields.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_seller_privileged_columns() FROM PUBLIC, anon, authenticated;

-- Restore exact pre-00019 guard_product_privileged_columns() (from 00013_final_security_fixes.sql:298-331)
CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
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
      NEW.approval_status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/admin reviewers may approve products, change lifecycle status, or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_product_privileged_columns() FROM PUBLIC, anon, authenticated;

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_contact_present;
ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_phone_e164;
ALTER TABLE public.users ALTER COLUMN email SET NOT NULL;

COMMIT;

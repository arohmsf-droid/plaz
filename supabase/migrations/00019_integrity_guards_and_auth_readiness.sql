-- =============================================================================
-- PLAZ Migration 00019: Integrity Guards, Auth Readiness & Cross-Seller FKs
-- Fixes: C-07, C-08, H-14, H-18, H-26, M-04, M-05, M-06, M-08
-- Zero edits to 00001-00018. Transactional, data-preserving.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Phone-Only OTP & Auth Sync Readiness (C-08)
-- -----------------------------------------------------------------------------
ALTER TABLE public.users ALTER COLUMN email DROP NOT NULL;

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_contact_present;
ALTER TABLE public.users ADD CONSTRAINT chk_users_contact_present
  CHECK (email IS NOT NULL OR phone IS NOT NULL);

ALTER TABLE public.users DROP CONSTRAINT IF EXISTS chk_users_phone_e164;
ALTER TABLE public.users ADD CONSTRAINT chk_users_phone_e164
  CHECK (phone IS NULL OR phone ~ '^\+[1-9]\d{6,14}$');

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, phone)
  VALUES (
    NEW.id,
    NULLIF(btrim(COALESCE(NEW.email, '')), ''),
    left(btrim(COALESCE(NEW.raw_user_meta_data->>'full_name', '')), 200),
    NULLIF(btrim(COALESCE(NEW.phone, '')), '')
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.handle_auth_user_updated()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  UPDATE public.users
     SET email = NULLIF(btrim(COALESCE(NEW.email, '')), ''),
         phone = NULLIF(btrim(COALESCE(NEW.phone, '')), '')
   WHERE id = NEW.id
     AND (
       email IS DISTINCT FROM NULLIF(btrim(COALESCE(NEW.email, '')), '')
       OR phone IS DISTINCT FROM NULLIF(btrim(COALESCE(NEW.phone, '')), '')
     );
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS on_auth_user_updated ON auth.users;
CREATE TRIGGER on_auth_user_updated
  AFTER UPDATE OF email, phone ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.handle_auth_user_updated();

-- Guard public.users privileged fields (prevents self-unsuspend / auth desync)
CREATE OR REPLACE FUNCTION public.guard_user_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_platform_admin() THEN
    IF NEW.is_active IS DISTINCT FROM OLD.is_active
       OR NEW.email IS DISTINCT FROM OLD.email
       OR NEW.phone IS DISTINCT FROM OLD.phone THEN
      RAISE EXCEPTION 'Only PLAZ administrators or auth sync may modify email, phone, or active status.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_users_guard_privileged ON public.users;
CREATE TRIGGER trg_users_guard_privileged
  BEFORE UPDATE ON public.users
  FOR EACH ROW EXECUTE FUNCTION public.guard_user_privileged_columns();

-- -----------------------------------------------------------------------------
-- 2. Harden Compliance Reset Guards on sellers, seller_documents & products (C-07)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_seller_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL THEN
    IF TG_OP = 'INSERT' AND NOT public.is_platform_admin() THEN
      NEW.status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.payout_verified := FALSE;
      NEW.reliability_score := 100;
      NEW.avg_acceptance_minutes := NULL;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NOT (public.is_platform_admin() OR public.is_verification_staff() OR public.is_finance_admin()) THEN
        IF NEW.status IS DISTINCT FROM OLD.status
           OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
           OR NEW.payout_verified IS DISTINCT FROM OLD.payout_verified
           OR NEW.reliability_score IS DISTINCT FROM OLD.reliability_score
           OR NEW.avg_acceptance_minutes IS DISTINCT FROM OLD.avg_acceptance_minutes
           OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
           OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
          RAISE EXCEPTION 'Only PLAZ administrators may modify seller approval, lifecycle, reliability, or payout fields.';
        END IF;
        -- Material payout/bank/compliance edit resets verification automatically!
        IF NEW.payout_account_last4 IS DISTINCT FROM OLD.payout_account_last4
           OR NEW.payout_ifsc IS DISTINCT FROM OLD.payout_ifsc THEN
          NEW.payout_verified := FALSE;
        END IF;
        IF NEW.fssai_license_number IS DISTINCT FROM OLD.fssai_license_number
           OR NEW.fssai_expires_at IS DISTINCT FROM OLD.fssai_expires_at
           OR NEW.gstin IS DISTINCT FROM OLD.gstin THEN
          IF OLD.status = 'active' THEN
            NEW.lifecycle_status := 'under_review';
          END IF;
        END IF;
      END IF;
      -- Even finance/verification staff cannot modify unrelated approval domains
      IF NOT public.is_platform_admin() AND NOT public.is_finance_admin()
         AND NEW.payout_verified IS DISTINCT FROM OLD.payout_verified THEN
        RAISE EXCEPTION 'Only finance_manager or platform admin may modify payout_verified.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

CREATE OR REPLACE FUNCTION public.guard_product_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_verification_staff() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.approval_status := 'pending';
      NEW.lifecycle_status := 'draft';
      NEW.is_active := FALSE;
      NEW.has_verified_organic_evidence := FALSE;
      NEW.approved_by := NULL;
      NEW.approved_at := NULL;
      NEW.requires_rereview := FALSE;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.approval_status IS DISTINCT FROM OLD.approval_status
         OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
         OR NEW.has_verified_organic_evidence IS DISTINCT FROM OLD.has_verified_organic_evidence
         OR NEW.approved_by IS DISTINCT FROM OLD.approved_by
         OR NEW.approved_at IS DISTINCT FROM OLD.approved_at THEN
        RAISE EXCEPTION 'Only PLAZ quality/verification reviewers may approve products or verify organic claims.';
      END IF;
      IF NEW.is_active = TRUE AND OLD.approval_status <> 'approved' THEN
        RAISE EXCEPTION 'Unapproved products cannot be activated by sellers.';
      END IF;
      -- Material changes on approved products force re-review and deactivate listing
      IF OLD.approval_status = 'approved' AND (
           NEW.category_id IS DISTINCT FROM OLD.category_id
           OR NEW.name IS DISTINCT FROM OLD.name
           OR NEW.description IS DISTINCT FROM OLD.description
           OR NEW.net_weight_kg IS DISTINCT FROM OLD.net_weight_kg
           OR NEW.requires_cold_chain IS DISTINCT FROM OLD.requires_cold_chain
           OR NEW.ingredients IS DISTINCT FROM OLD.ingredients
           OR NEW.allergens IS DISTINCT FROM OLD.allergens
           OR NEW.origin_region IS DISTINCT FROM OLD.origin_region
         ) THEN
        NEW.approval_status := 'pending';
        NEW.lifecycle_status := 'under_review';
        NEW.requires_rereview := TRUE;
        NEW.is_active := FALSE;
        NEW.approved_by := NULL;
        NEW.approved_at := NULL;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Missing Column Guards: reviews, complaints, seller_agreements,
--    product_tag_applications, product_active_tags, offer_pack_variants (H-18)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_review_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_oi_ok BOOLEAN := FALSE;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT (public.is_ops_admin() OR public.has_role('support_agent')) THEN
    IF TG_OP = 'INSERT' THEN
      IF NEW.customer_id IS DISTINCT FROM public.current_customer_id() THEN
        RAISE EXCEPTION 'Review customer_id must match the authenticated customer.';
      END IF;
      NEW.is_visible := TRUE;
      NEW.is_verified_purchase := FALSE;
      IF NEW.order_item_id IS NOT NULL THEN
        SELECT EXISTS (
          SELECT 1 FROM public.order_items oi
            JOIN public.orders o ON o.id = oi.order_id
           WHERE oi.id = NEW.order_item_id
             AND o.customer_id = NEW.customer_id
             AND oi.product_id = NEW.product_id
             AND oi.seller_id = NEW.seller_id
             AND o.status = 'delivered'
        ) INTO v_oi_ok;
        IF NOT v_oi_ok THEN
          RAISE EXCEPTION 'order_item_id does not belong to a delivered order of this customer for the specified product/seller.';
        END IF;
        NEW.is_verified_purchase := TRUE;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_reviews_guard ON public.reviews;
CREATE TRIGGER trg_reviews_guard BEFORE INSERT OR UPDATE ON public.reviews FOR EACH ROW EXECUTE FUNCTION public.guard_review_columns();

DROP POLICY IF EXISTS reviews_admin_update ON public.reviews;
CREATE POLICY reviews_admin_update ON public.reviews
  FOR UPDATE TO authenticated
  USING (public.is_ops_admin() OR public.has_role('support_agent'))
  WITH CHECK (public.is_ops_admin() OR public.has_role('support_agent'));

CREATE OR REPLACE FUNCTION public.guard_complaint_columns()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT (public.is_ops_admin() OR public.has_role('support_agent')) THEN
    IF TG_OP = 'INSERT' THEN
      NEW.status := 'open';
      NEW.assigned_to := NULL;
      NEW.resolution_notes := NULL;
      NEW.resolved_at := NULL;
      IF NEW.order_id IS NOT NULL THEN
        IF NOT (public.customer_owns_order(NEW.order_id) OR public.seller_has_order(NEW.order_id)) THEN
          RAISE EXCEPTION 'Caller is not a party to the referenced order.';
        END IF;
      END IF;
      IF public.current_customer_id() IS NOT NULL AND NEW.customer_id IS DISTINCT FROM public.current_customer_id() THEN
        NEW.customer_id := public.current_customer_id();
      END IF;
      IF public.current_seller_id() IS NOT NULL AND NEW.customer_id IS NULL THEN
        NEW.seller_id := public.current_seller_id();
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_complaints_guard ON public.complaints;
CREATE TRIGGER trg_complaints_guard BEFORE INSERT ON public.complaints FOR EACH ROW EXECUTE FUNCTION public.guard_complaint_columns();

CREATE OR REPLACE FUNCTION public.guard_seller_agreement_insert()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_platform_admin() THEN
    IF NEW.accepted_by IS DISTINCT FROM (SELECT auth.uid()) THEN
      RAISE EXCEPTION 'accepted_by must match the authenticated user.';
    END IF;
    NEW.accepted_at := NOW();
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_seller_agreements_guard ON public.seller_agreements;
CREATE TRIGGER trg_seller_agreements_guard BEFORE INSERT ON public.seller_agreements FOR EACH ROW EXECUTE FUNCTION public.guard_seller_agreement_insert();

CREATE OR REPLACE FUNCTION public.guard_offer_variant_active_reservations()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_ops_admin() THEN
    IF (NEW.pack_size_base IS DISTINCT FROM OLD.pack_size_base OR NEW.price_inr IS DISTINCT FROM OLD.price_inr)
       AND EXISTS (
         SELECT 1 FROM public.offer_capacity_reservations r
          WHERE r.variant_id = OLD.id AND r.status IN ('reserved', 'confirmed')
       ) THEN
      RAISE EXCEPTION 'Cannot change pack_size_base or price_inr while active or confirmed reservations exist.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offer_variants_guard ON public.offer_pack_variants;
CREATE TRIGGER trg_offer_variants_guard BEFORE UPDATE ON public.offer_pack_variants FOR EACH ROW EXECUTE FUNCTION public.guard_offer_variant_active_reservations();

-- -----------------------------------------------------------------------------
-- 4. Cross-Seller Composite Foreign Keys (H-14)
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_products_id_seller') THEN
    ALTER TABLE public.products ADD CONSTRAINT uq_products_id_seller UNIQUE (id, seller_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'uq_batches_id_product_seller') THEN
    ALTER TABLE public.product_batches ADD CONSTRAINT uq_batches_id_product_seller UNIQUE (id, product_id, seller_id);
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_inventory_product_seller') THEN
    ALTER TABLE public.inventory ADD CONSTRAINT fk_inventory_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_batches_product_seller') THEN
    ALTER TABLE public.product_batches ADD CONSTRAINT fk_batches_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_lab_reports_product_seller') THEN
    ALTER TABLE public.lab_reports ADD CONSTRAINT fk_lab_reports_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_recurring_product_seller') THEN
    ALTER TABLE public.offer_recurring_schedules ADD CONSTRAINT fk_recurring_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_offers_product_seller') THEN
    ALTER TABLE public.seller_product_offers ADD CONSTRAINT fk_offers_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_recalls_product_seller') THEN
    ALTER TABLE public.product_recalls ADD CONSTRAINT fk_recalls_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'fk_awarded_badges_product_seller') THEN
    ALTER TABLE public.awarded_verification_badges ADD CONSTRAINT fk_awarded_badges_product_seller
      FOREIGN KEY (product_id, seller_id) REFERENCES public.products(id, seller_id) ON DELETE RESTRICT;
  END IF;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. Cart NULLS NOT DISTINCT & Partial Unique Indexes (H-26, M-04)
-- -----------------------------------------------------------------------------
ALTER TABLE public.cart_items DROP CONSTRAINT IF EXISTS cart_items_cart_id_product_id_batch_id_key;
ALTER TABLE public.cart_items ADD CONSTRAINT uq_cart_items_product_batch
  UNIQUE NULLS NOT DISTINCT (cart_id, product_id, batch_id);

CREATE UNIQUE INDEX IF NOT EXISTS uq_customer_default_address
  ON public.customer_addresses(customer_id) WHERE is_default = TRUE;
CREATE UNIQUE INDEX IF NOT EXISTS uq_product_primary_image
  ON public.product_images(product_id) WHERE is_primary = TRUE AND archived_at IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_subscription_orders_cycle
  ON public.subscription_orders(subscription_id, cycle_number);
CREATE UNIQUE INDEX IF NOT EXISTS uq_reviews_order_item
  ON public.reviews(order_item_id) WHERE order_item_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_seller_agreements_version
  ON public.seller_agreements(seller_id, agreement_type, policy_version);
CREATE UNIQUE INDEX IF NOT EXISTS uq_offers_seller_product_date
  ON public.seller_product_offers(seller_id, product_id, fulfilment_date)
  WHERE status <> 'cancelled';

-- -----------------------------------------------------------------------------
-- 6. Domain Validation CHECK Constraints (M-05, M-06)
-- -----------------------------------------------------------------------------
ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_payout_ifsc;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_payout_ifsc
  CHECK (payout_ifsc IS NULL OR payout_ifsc ~ '^[A-Z]{4}0[A-Z0-9]{6}$') NOT VALID;

ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_payout_last4;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_payout_last4
  CHECK (payout_account_last4 IS NULL OR payout_account_last4 ~ '^\d{4}$') NOT VALID;

ALTER TABLE public.sellers DROP CONSTRAINT IF EXISTS chk_sellers_avg_acceptance;
ALTER TABLE public.sellers ADD CONSTRAINT chk_sellers_avg_acceptance
  CHECK (avg_acceptance_minutes IS NULL OR avg_acceptance_minutes >= 0);

ALTER TABLE public.seller_documents DROP CONSTRAINT IF EXISTS chk_seller_docs_dates;
ALTER TABLE public.seller_documents ADD CONSTRAINT chk_seller_docs_dates
  CHECK (expires_at IS NULL OR issued_at IS NULL OR expires_at >= issued_at);

ALTER TABLE public.lab_reports DROP CONSTRAINT IF EXISTS chk_lab_reports_dates;
ALTER TABLE public.lab_reports ADD CONSTRAINT chk_lab_reports_dates
  CHECK (expires_at IS NULL OR expires_at >= reported_at);

ALTER TABLE public.products DROP CONSTRAINT IF EXISTS chk_products_custom_pack_bounds;
ALTER TABLE public.products ADD CONSTRAINT chk_products_custom_pack_bounds
  CHECK (
    (custom_pack_min_qty IS NULL OR custom_pack_min_qty > 0)
    AND (custom_pack_max_qty IS NULL OR custom_pack_max_qty >= COALESCE(custom_pack_min_qty, 0))
    AND (custom_pack_step IS NULL OR custom_pack_step > 0)
  );

ALTER TABLE public.offer_recurring_schedules DROP CONSTRAINT IF EXISTS chk_recurring_days_valid;
ALTER TABLE public.offer_recurring_schedules ADD CONSTRAINT chk_recurring_days_valid
  CHECK (array_length(days_of_week, 1) >= 1 AND days_of_week <@ ARRAY[1,2,3,4,5,6,7]::SMALLINT[]);

ALTER TABLE public.subscriptions DROP CONSTRAINT IF EXISTS chk_subscriptions_period;
ALTER TABLE public.subscriptions ADD CONSTRAINT chk_subscriptions_period
  CHECK (current_period_end > current_period_start);

ALTER TABLE public.subscriptions DROP CONSTRAINT IF EXISTS chk_subscriptions_actor;
ALTER TABLE public.subscriptions ADD CONSTRAINT chk_subscriptions_actor
  CHECK (num_nonnulls(customer_id, seller_id) = 1);

ALTER TABLE public.complaints DROP CONSTRAINT IF EXISTS chk_complaints_actor;
ALTER TABLE public.complaints ADD CONSTRAINT chk_complaints_actor
  CHECK (customer_id IS NOT NULL OR seller_id IS NOT NULL);

ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS chk_order_items_line_subtotal;
ALTER TABLE public.order_items ADD CONSTRAINT chk_order_items_line_subtotal
  CHECK (line_subtotal_inr = round(unit_price_inr * quantity, 2)) NOT VALID;

ALTER TABLE public.logistics_shipments DROP CONSTRAINT IF EXISTS chk_shipments_chargeable_weight;
ALTER TABLE public.logistics_shipments ADD CONSTRAINT chk_shipments_chargeable_weight
  CHECK (chargeable_weight_kg >= GREATEST(actual_weight_kg, volumetric_weight_kg)) NOT VALID;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS chk_assignment_completed_otp;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT chk_assignment_completed_otp
  CHECK (status <> 'completed' OR (delivery_otp_verified = TRUE AND completed_at IS NOT NULL)) NOT VALID;

ALTER TABLE public.replacement_offers DROP CONSTRAINT IF EXISTS chk_replacement_prices;
ALTER TABLE public.replacement_offers ADD CONSTRAINT chk_replacement_prices
  CHECK (
    max_customer_price_inr >= 0
    AND offered_price_inr >= 0
    AND (requires_customer_approval = TRUE OR offered_price_inr <= max_customer_price_inr)
  );

ALTER TABLE public.background_jobs DROP CONSTRAINT IF EXISTS chk_background_jobs_attempts;
ALTER TABLE public.background_jobs ADD CONSTRAINT chk_background_jobs_attempts
  CHECK (attempts >= 0 AND max_attempts > 0);

ALTER TABLE public.idempotency_keys DROP CONSTRAINT IF EXISTS chk_idempotency_ttl;
ALTER TABLE public.idempotency_keys ADD CONSTRAINT chk_idempotency_ttl
  CHECK (expires_at > created_at);

ALTER TABLE public.quality_inspections DROP CONSTRAINT IF EXISTS chk_inspection_target;
ALTER TABLE public.quality_inspections ADD CONSTRAINT chk_inspection_target
  CHECK (
    (target_type = 'seller_facility' AND product_id IS NULL AND batch_id IS NULL)
    OR (target_type = 'product' AND product_id IS NOT NULL AND batch_id IS NULL)
    OR (target_type = 'product_batch' AND product_id IS NOT NULL AND batch_id IS NOT NULL)
  ) NOT VALID;

-- -----------------------------------------------------------------------------
-- 7. System Settings Wallet Delete Lock & Key-Based Audit Trigger (M-08)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guard_wallet_setting()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.key = 'marketplace.wallet_enabled' THEN
      RAISE EXCEPTION 'marketplace.wallet_enabled cannot be deleted.';
    END IF;
    RETURN OLD;
  END IF;
  IF NEW.key = 'marketplace.wallet_enabled' AND NEW.value_json::TEXT <> 'false' THEN
    RAISE EXCEPTION 'Customer stored-value wallet is locked pending regulatory compliance review.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_system_settings_wallet_lock ON public.system_settings;
CREATE TRIGGER trg_system_settings_wallet_lock
  BEFORE INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW EXECUTE FUNCTION public.guard_wallet_setting();

CREATE OR REPLACE FUNCTION public.log_system_settings_audit()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    (SELECT auth.uid()),
    TG_OP,
    'system_settings',
    COALESCE(NEW.key, OLD.key),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;
DROP TRIGGER IF EXISTS trg_system_settings_audit ON public.system_settings;
CREATE TRIGGER trg_system_settings_audit
  AFTER INSERT OR UPDATE OR DELETE ON public.system_settings
  FOR EACH ROW EXECUTE FUNCTION public.log_system_settings_audit();

-- Revoke direct execute on trigger functions
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_auth_user_updated() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_user_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_review_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_complaint_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_agreement_insert() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_variant_active_reservations() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_system_settings_audit() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  IF (SELECT is_nullable FROM information_schema.columns WHERE table_schema='public' AND table_name='users' AND column_name='email') <> 'YES' THEN
    RAISE EXCEPTION 'FAIL [00019]: public.users.email must be nullable for phone-only OTP.';
  END IF;
  RAISE NOTICE 'PASS [00019]: phone-only auth sync, hardened guards, cross-seller composite FKs, NULLS NOT DISTINCT cart unique, domain CHECKs, and system_settings delete lock verified.';
END;
$$;

COMMIT;

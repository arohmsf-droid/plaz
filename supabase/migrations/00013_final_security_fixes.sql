-- =============================================================================
-- PLAZ Migration 00013: Final Security & Concurrency Hardening (Additive)
-- Fixes:
--   1. reserve_offer_capacity: auth check, customer check, TTL bounds (1..30m),
--      idempotency isolation (no cross-user leak), reject expired retries.
--   2. release_expired_offer_reservations() with FOR UPDATE SKIP LOCKED
--      (prevents double decrementing reservations).
--   3. confirm_offer_reservation() (service-role / admin only, rejects expired).
--   4. Column-level guards on sellers, products, and seller_product_offers
--      (blocks seller tampering with lifecycle_status, reliability_score,
--       reserved_capacity_base, confirmed_capacity_base, cancelled_capacity_base).
--   5. Restrict offer_variants_read (no public leak of draft/cancelled/suspended).
--   6. Missing updated_at & audit triggers on 00011 tables.
--   7. Explicit REVOKE/GRANT EXECUTE across all public functions.
-- Safe & repeatable (CREATE OR REPLACE / DROP IF EXISTS — zero data loss).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Hardened reserve_offer_capacity (Auth, Ownership, TTL, Idempotency)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.reserve_offer_capacity(
  p_offer_id UUID,
  p_variant_id UUID,
  p_units INTEGER,
  p_idempotency_key TEXT,
  p_ttl_minutes INTEGER DEFAULT 15
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_customer_id UUID;
  v_clean_key TEXT;
  v_existing public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_variant public.offer_pack_variants%ROWTYPE;
  v_needed_base NUMERIC(12, 3);
  v_remaining NUMERIC(12, 3);
  v_res_id UUID;
BEGIN
  -- Require authenticated caller with a valid customer profile
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Authentication required to reserve offer capacity.';
  END IF;

  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Valid customer profile required to reserve offer capacity.';
  END IF;

  v_clean_key := trim(COALESCE(p_idempotency_key, ''));
  IF length(v_clean_key) < 8 THEN
    RAISE EXCEPTION 'Idempotency key must be at least 8 characters.';
  END IF;

  IF p_units IS NULL OR p_units <= 0 THEN
    RAISE EXCEPTION 'Units requested must be greater than zero.';
  END IF;

  IF p_ttl_minutes IS NULL OR p_ttl_minutes < 1 OR p_ttl_minutes > 30 THEN
    RAISE EXCEPTION 'Reservation TTL must be between 1 and 30 minutes.';
  END IF;

  -- Scoped idempotency lookup (never leak another customer's reservation)
  SELECT * INTO v_existing
    FROM public.offer_capacity_reservations
   WHERE idempotency_key = v_clean_key;

  IF FOUND THEN
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    IF v_existing.status IN ('expired', 'released') OR (v_existing.status = 'reserved' AND v_existing.expires_at <= NOW()) THEN
      RAISE EXCEPTION 'Reservation has expired or been released; please start a new checkout.';
    END IF;
    RETURN jsonb_build_object(
      'idempotent', TRUE,
      'reservation_id', v_existing.id,
      'status', v_existing.status,
      'expires_at', v_existing.expires_at
    );
  END IF;

  -- Serialize concurrent checkouts on the same dated offer row
  SELECT * INTO v_offer
    FROM public.seller_product_offers
   WHERE id = p_offer_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer not found.';
  END IF;

  IF v_offer.status <> 'open' THEN
    RAISE EXCEPTION 'Offer is not open for pre-orders (status: %).', v_offer.status;
  END IF;

  IF NOW() >= v_offer.customer_order_deadline THEN
    UPDATE public.seller_product_offers SET status = 'closed_deadline' WHERE id = p_offer_id;
    RAISE EXCEPTION 'Customer order deadline has passed for this offer.';
  END IF;

  SELECT * INTO v_variant
    FROM public.offer_pack_variants
   WHERE id = p_variant_id
     AND offer_id = p_offer_id
     AND is_active = TRUE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pack variant not found or inactive for this offer.';
  END IF;

  IF p_units < v_variant.min_order_qty OR p_units > v_variant.max_order_qty THEN
    RAISE EXCEPTION 'Quantity must be between % and %.', v_variant.min_order_qty, v_variant.max_order_qty;
  END IF;

  v_needed_base := round(v_variant.pack_size_base * p_units, 3);
  v_remaining := v_offer.total_capacity_base - v_offer.reserved_capacity_base - v_offer.confirmed_capacity_base;

  IF v_needed_base > v_remaining THEN
    IF v_remaining <= 0 THEN
      UPDATE public.seller_product_offers SET status = 'sold_out' WHERE id = p_offer_id;
    END IF;
    RAISE EXCEPTION 'Insufficient capacity. Remaining: % %, requested: % %.',
      v_remaining, v_offer.base_unit, v_needed_base, v_offer.base_unit;
  END IF;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base + v_needed_base,
         status = CASE
           WHEN (reserved_capacity_base + v_needed_base + confirmed_capacity_base) >= total_capacity_base
           THEN 'sold_out'
           ELSE status
         END
   WHERE id = p_offer_id;

  INSERT INTO public.offer_capacity_reservations (
    offer_id, variant_id, customer_id, idempotency_key, units_requested,
    capacity_base_reserved, status, expires_at
  )
  VALUES (
    p_offer_id, p_variant_id, v_customer_id, v_clean_key, p_units,
    v_needed_base, 'reserved', NOW() + make_interval(mins => p_ttl_minutes)
  )
  RETURNING id INTO v_res_id;

  RETURN jsonb_build_object(
    'idempotent', FALSE,
    'reservation_id', v_res_id,
    'reserved_base', v_needed_base,
    'base_unit', v_offer.base_unit,
    'expires_at', NOW() + make_interval(mins => p_ttl_minutes)
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Double-Release-Proof Expired Reservation Sweeper
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.release_expired_offer_reservations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_res RECORD;
  v_released_count INTEGER := 0;
BEGIN
  FOR v_res IN
    SELECT id, offer_id, capacity_base_reserved
      FROM public.offer_capacity_reservations
     WHERE status = 'reserved'
       AND expires_at <= NOW()
       FOR UPDATE SKIP LOCKED
  LOOP
    -- Atomic state transition ensures a reservation can NEVER be decremented twice
    UPDATE public.offer_capacity_reservations
       SET status = 'expired',
           released_reason = 'ttl_expired'
     WHERE id = v_res.id
       AND status = 'reserved';

    IF FOUND THEN
      UPDATE public.seller_product_offers
         SET reserved_capacity_base = GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved),
             status = CASE
               WHEN status = 'sold_out'
                    AND NOW() < customer_order_deadline
                    AND (total_capacity_base - GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved) - confirmed_capacity_base) > 0
               THEN 'open'
               ELSE status
             END
       WHERE id = v_res.offer_id;

      v_released_count := v_released_count + 1;
    END IF;
  END LOOP;

  RETURN v_released_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Confirm Reservation Atomically (Rejects Expired Reservations)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_offer_reservation(
  p_reservation_id UUID,
  p_order_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_res public.offer_capacity_reservations%ROWTYPE;
BEGIN
  -- Strictly server-side (service_role) or admin caller
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    RAISE EXCEPTION 'Only server-side payment verification or admins may confirm reservations.';
  END IF;

  SELECT * INTO v_res
    FROM public.offer_capacity_reservations
   WHERE id = p_reservation_id
     FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation not found.';
  END IF;

  IF v_res.status = 'confirmed' THEN
    RETURN jsonb_build_object('idempotent', TRUE, 'status', 'confirmed');
  END IF;

  IF v_res.status <> 'reserved' OR v_res.expires_at <= NOW() THEN
    -- Mark exception so ops triggers refund/replacement instead of silent oversell
    UPDATE public.offer_capacity_reservations
       SET status = 'exception_oversold',
           order_id = p_order_id,
           released_reason = 'late_payment_after_expiry'
     WHERE id = p_reservation_id AND status = 'reserved';
    RAISE EXCEPTION 'Reservation expired or invalid; route payment to exception/refund workflow.';
  END IF;

  UPDATE public.offer_capacity_reservations
     SET status = 'confirmed',
         order_id = p_order_id
   WHERE id = p_reservation_id;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = GREATEST(0, reserved_capacity_base - v_res.capacity_base_reserved),
         confirmed_capacity_base = confirmed_capacity_base + v_res.capacity_base_reserved
   WHERE id = v_res.offer_id;

  RETURN jsonb_build_object('idempotent', FALSE, 'status', 'confirmed', 'reservation_id', p_reservation_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. Strengthen Column-Level Guards on sellers, products & seller_product_offers
-- -----------------------------------------------------------------------------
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

-- Prevent sellers from directly tampering with reserved/confirmed/cancelled capacity counters
CREATE OR REPLACE FUNCTION public.guard_offer_privileged_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.reserved_capacity_base := 0;
      NEW.confirmed_capacity_base := 0;
      NEW.cancelled_capacity_base := 0;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.reserved_capacity_base IS DISTINCT FROM OLD.reserved_capacity_base
         OR NEW.confirmed_capacity_base IS DISTINCT FROM OLD.confirmed_capacity_base
         OR NEW.cancelled_capacity_base IS DISTINCT FROM OLD.cancelled_capacity_base THEN
        RAISE EXCEPTION 'Reserved, confirmed, and cancelled capacity counters are system-managed and cannot be modified directly.';
      END IF;
      IF NEW.total_capacity_base < (OLD.reserved_capacity_base + OLD.confirmed_capacity_base) THEN
        RAISE EXCEPTION 'Total capacity cannot be reduced below committed (reserved + confirmed) quantity.';
      END IF;
    END IF;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base THEN
    INSERT INTO public.offer_events (offer_id, actor_user_id, event_type, before_json, after_json)
    VALUES (
      NEW.id,
      auth.uid(),
      'capacity_changed',
      jsonb_build_object('total_capacity_base', OLD.total_capacity_base),
      jsonb_build_object('total_capacity_base', NEW.total_capacity_base)
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_offers_guard_privileged ON public.seller_product_offers;
CREATE TRIGGER trg_offers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.seller_product_offers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_offer_privileged_columns();

-- -----------------------------------------------------------------------------
-- 5. Restrict offer_variants_read (No Public Leak of Unpublished/Cancelled Offers)
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (
    EXISTS (
      SELECT 1 FROM public.seller_product_offers o
      WHERE o.id = offer_id
        AND (
          o.status IN ('open', 'sold_out', 'scheduled')
          OR o.seller_id = public.current_seller_id()
          OR public.is_admin()
        )
    )
  );

-- -----------------------------------------------------------------------------
-- 6. Missing updated_at & Audit Triggers on 00011 Mutable/Sensitive Tables
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'product_tag_applications',
    'offer_recurring_schedules',
    'seller_product_offers',
    'offer_capacity_reservations',
    'order_fulfilment_groups',
    'product_recalls',
    'knowledge_articles'
  ]
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_updated_at ON public.%I;', tbl, tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'product_active_tags',
    'seller_product_offers',
    'product_recalls',
    'maker_checker_approvals'
  ]
  LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_%I_audit ON public.%I;', tbl, tbl);
    EXECUTE format(
      'CREATE TRIGGER trg_%I_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. Explicit REVOKE / GRANT EXECUTE Permissions on Public Functions
-- -----------------------------------------------------------------------------
-- Trigger & internal functions: block direct RPC execution by PUBLIC / anon / authenticated
REVOKE ALL ON FUNCTION public.set_updated_at() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.prevent_immutable_mutation() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_admin_audit() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_document_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_product_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_customer_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_wallet_setting() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_privileged_columns() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_awarded_badge_evidence() FROM PUBLIC, anon, authenticated;

-- Privileged capacity RPCs
REVOKE ALL ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) TO authenticated, service_role;

REVOKE ALL ON FUNCTION public.release_expired_offer_reservations() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_offer_reservations() TO service_role;

REVOKE ALL ON FUNCTION public.confirm_offer_reservation(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_offer_reservation(UUID, UUID) TO authenticated, service_role;

-- Read-only STABLE RLS helper functions must remain callable for RLS policy evaluation
GRANT EXECUTE ON FUNCTION public.has_role(public.plaz_role) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.is_admin() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_seller_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_customer_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.current_delivery_partner_id() TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.seller_has_order(UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.customer_owns_order(UUID) TO anon, authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.partner_assigned_to_shipment(UUID) TO anon, authenticated, service_role;

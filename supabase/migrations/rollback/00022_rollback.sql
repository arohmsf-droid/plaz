-- =============================================================================
-- PLAZ Rollback Script for Migration 00022 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Restores 00013 RPC/trigger behavior. Preserves all offer & reservation rows.
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_replacement_offers_guard ON public.replacement_offers;
DROP FUNCTION IF EXISTS public.guard_replacement_offer_status();

DROP TRIGGER IF EXISTS trg_offers_log_event ON public.seller_product_offers;
DROP FUNCTION IF EXISTS public.log_offer_privileged_event();
DROP TRIGGER IF EXISTS trg_offers_guard_privileged ON public.seller_product_offers;

-- Restore exact pre-00022 guard_offer_privileged_columns() (from 00013_final_security_fixes.sql:334-371)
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
REVOKE ALL ON FUNCTION public.guard_offer_privileged_columns() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER trg_offers_guard_privileged
  BEFORE INSERT OR UPDATE ON public.seller_product_offers
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_offer_privileged_columns();

-- Restore exact pre-00022 reserve_offer_capacity() (from 00013_final_security_fixes.sql:21-157)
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
REVOKE ALL ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) TO authenticated, service_role;

-- Restore exact pre-00022 release_expired_offer_reservations() (from 00013_final_security_fixes.sql:162-204)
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
REVOKE ALL ON FUNCTION public.release_expired_offer_reservations() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_offer_reservations() TO service_role;

-- Restore exact pre-00022 confirm_offer_reservation() (from 00013_final_security_fixes.sql:209-261)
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
REVOKE ALL ON FUNCTION public.confirm_offer_reservation(UUID, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.confirm_offer_reservation(UUID, UUID) TO authenticated, service_role;

COMMIT;

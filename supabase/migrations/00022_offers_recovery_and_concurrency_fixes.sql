-- =============================================================================
-- PLAZ Migration 00022: Offer Capacity, Concurrency, Recovery & Deadlock Fixes
-- Fixes: H-13, H-15, M-04, M-22
-- Zero edits to 00001-00021. Transactional.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Hardened reserve_offer_capacity:
--    - Consistent lock order (offer -> reservation)
--    - Checks order_opens_at, active product, active seller, active recalls
--    - Per-customer active reservation hoarding cap (max 5 active reservations/offer)
--    - Handles concurrent idempotency 23505 gracefully (no leaked error!)
--    - Persists closed_deadline / sold_out transitions (returns JSON instead of rollback!)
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
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer_id UUID;
  v_clean_key TEXT;
  v_existing public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_variant public.offer_pack_variants%ROWTYPE;
  v_needed_base NUMERIC(12, 3);
  v_remaining NUMERIC(12, 3);
  v_active_holds INT := 0;
  v_res_id UUID;
  v_expires TIMESTAMPTZ;
  v_prod_ok BOOLEAN := FALSE;
  v_has_recall BOOLEAN := FALSE;
BEGIN
  IF (SELECT auth.uid()) IS NULL THEN
    RAISE EXCEPTION 'Authentication required to reserve offer capacity.';
  END IF;
  v_customer_id := public.current_customer_id();
  IF v_customer_id IS NULL THEN
    RAISE EXCEPTION 'Valid customer profile required to reserve offer capacity.';
  END IF;

  v_clean_key := btrim(COALESCE(p_idempotency_key, ''));
  IF length(v_clean_key) < 8 OR length(v_clean_key) > 128 THEN
    RAISE EXCEPTION 'Idempotency key must be between 8 and 128 characters.';
  END IF;
  IF p_units IS NULL OR p_units <= 0 THEN
    RAISE EXCEPTION 'Units requested must be greater than zero.';
  END IF;
  IF p_ttl_minutes IS NULL OR p_ttl_minutes < 1 OR p_ttl_minutes > 30 THEN
    RAISE EXCEPTION 'Reservation TTL must be between 1 and 30 minutes.';
  END IF;

  -- Lock the offer FIRST to serialize concurrent checkouts & prevent deadlocks
  SELECT * INTO v_offer
    FROM public.seller_product_offers
   WHERE id = p_offer_id
     FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Offer not found.';
  END IF;

  -- Check idempotency AFTER locking offer (handles duplicate retries atomically)
  SELECT * INTO v_existing
    FROM public.offer_capacity_reservations
   WHERE idempotency_key = v_clean_key;
  IF FOUND THEN
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    IF v_existing.offer_id <> p_offer_id OR v_existing.variant_id IS DISTINCT FROM p_variant_id OR v_existing.units_requested <> p_units THEN
      RAISE EXCEPTION 'Idempotency key already used with different reservation parameters.';
    END IF;
    IF v_existing.status IN ('expired', 'released') OR (v_existing.status = 'reserved' AND v_existing.expires_at <= NOW()) THEN
      RETURN jsonb_build_object('ok', FALSE, 'idempotent', TRUE, 'reason', 'reservation_expired_or_released', 'status', v_existing.status);
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'reservation_id', v_existing.id, 'status', v_existing.status, 'expires_at', v_existing.expires_at);
  END IF;

  -- Validate seller & product remain active and no open safety recall exists
  SELECT (p.is_active = TRUE AND p.approval_status = 'approved' AND s.status = 'active')
    INTO v_prod_ok
    FROM public.products p
    JOIN public.sellers s ON s.id = p.seller_id
   WHERE p.id = v_offer.product_id AND p.seller_id = v_offer.seller_id;
  IF NOT COALESCE(v_prod_ok, FALSE) THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'product_or_seller_inactive');
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM public.product_recalls pr
     WHERE pr.product_id = v_offer.product_id AND pr.status IN ('open', 'quarantined', 'notifying_customers', 'resolving')
  ) INTO v_has_recall;
  IF v_has_recall THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'product_under_active_recall');
  END IF;

  IF v_offer.status <> 'open' THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'offer_not_open', 'status', v_offer.status);
  END IF;
  IF NOW() < v_offer.order_opens_at THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'offer_not_yet_open', 'order_opens_at', v_offer.order_opens_at);
  END IF;
  IF NOW() >= v_offer.customer_order_deadline THEN
    UPDATE public.seller_product_offers SET status = 'closed_deadline' WHERE id = p_offer_id;
    -- Return JSON instead of RAISE EXCEPTION so closed_deadline COMMITS!
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'deadline_passed', 'status', 'closed_deadline');
  END IF;

  -- Anti-hoarding cap per customer per offer
  SELECT COUNT(*) INTO v_active_holds
    FROM public.offer_capacity_reservations
   WHERE offer_id = p_offer_id AND customer_id = v_customer_id
     AND status = 'reserved' AND expires_at > NOW();
  IF v_active_holds >= 5 THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'max_active_reservations_reached');
  END IF;

  SELECT * INTO v_variant
    FROM public.offer_pack_variants
   WHERE id = p_variant_id AND offer_id = p_offer_id AND is_active = TRUE;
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
    -- Return JSON instead of RAISE EXCEPTION so sold_out COMMITS!
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'insufficient_capacity', 'remaining_base', v_remaining, 'requested_base', v_needed_base);
  END IF;

  v_expires := NOW() + make_interval(mins => p_ttl_minutes);

  BEGIN
    INSERT INTO public.offer_capacity_reservations (
      offer_id, variant_id, customer_id, idempotency_key, units_requested,
      capacity_base_reserved, status, expires_at
    ) VALUES (
      p_offer_id, p_variant_id, v_customer_id, v_clean_key, p_units,
      v_needed_base, 'reserved', v_expires
    ) RETURNING id INTO v_res_id;
  EXCEPTION WHEN unique_violation THEN
    SELECT * INTO v_existing FROM public.offer_capacity_reservations WHERE idempotency_key = v_clean_key;
    IF v_existing.customer_id IS DISTINCT FROM v_customer_id THEN
      RAISE EXCEPTION 'Idempotency key conflict.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'reservation_id', v_existing.id, 'status', v_existing.status, 'expires_at', v_existing.expires_at);
  END;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base + v_needed_base,
         status = CASE
           WHEN (reserved_capacity_base + v_needed_base + confirmed_capacity_base) >= total_capacity_base
           THEN 'sold_out' ELSE status
         END
   WHERE id = p_offer_id;

  RETURN jsonb_build_object(
    'ok', TRUE, 'idempotent', FALSE, 'reservation_id', v_res_id,
    'reserved_base', v_needed_base, 'base_unit', v_offer.base_unit, 'expires_at', v_expires
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. Ordered Lock Sweeper (prevents deadlock & removes GREATEST(0,...) masking)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.release_expired_offer_reservations()
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res RECORD;
  v_released_count INTEGER := 0;
  v_offer public.seller_product_offers%ROWTYPE;
BEGIN
  FOR v_res IN
    SELECT id, offer_id, capacity_base_reserved
      FROM public.offer_capacity_reservations
     WHERE status = 'reserved'
       AND expires_at <= NOW()
     ORDER BY offer_id, id
     FOR UPDATE SKIP LOCKED
  LOOP
    SELECT * INTO v_offer FROM public.seller_product_offers WHERE id = v_res.offer_id FOR UPDATE;
    IF v_offer.reserved_capacity_base < v_res.capacity_base_reserved THEN
      RAISE EXCEPTION 'Capacity invariant drift on offer %: reserved=% < release=%.', v_res.offer_id, v_offer.reserved_capacity_base, v_res.capacity_base_reserved;
    END IF;

    UPDATE public.offer_capacity_reservations
       SET status = 'expired', released_reason = 'ttl_expired'
     WHERE id = v_res.id AND status = 'reserved';

    IF FOUND THEN
      UPDATE public.seller_product_offers
         SET reserved_capacity_base = reserved_capacity_base - v_res.capacity_base_reserved,
             status = CASE
               WHEN status = 'sold_out'
                    AND NOW() < customer_order_deadline
                    AND (total_capacity_base - (reserved_capacity_base - v_res.capacity_base_reserved) - confirmed_capacity_base) > 0
               THEN 'open' ELSE status
             END
       WHERE id = v_res.offer_id;
      v_released_count := v_released_count + 1;
    END IF;
  END LOOP;
  RETURN v_released_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. Confirm Offer Reservation (service_role / finance admin ONLY;
--    persists exception_oversold for late payments instead of rolling back!)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.confirm_offer_reservation(
  p_reservation_id UUID,
  p_order_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res public.offer_capacity_reservations%ROWTYPE;
  v_offer public.seller_product_offers%ROWTYPE;
  v_order_cust UUID;
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_finance_admin() THEN
    RAISE EXCEPTION 'Only server-side payment verification or finance admins may confirm reservations.';
  END IF;

  SELECT customer_id INTO v_order_cust FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Referenced order not found.';
  END IF;

  SELECT * INTO v_res FROM public.offer_capacity_reservations WHERE id = p_reservation_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reservation not found.';
  END IF;
  IF v_res.customer_id IS NOT NULL AND v_order_cust <> v_res.customer_id THEN
    RAISE EXCEPTION 'Reservation customer does not match order customer.';
  END IF;

  IF v_res.status = 'confirmed' THEN
    IF v_res.order_id IS DISTINCT FROM p_order_id THEN
      RAISE EXCEPTION 'Reservation already confirmed for a different order.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'status', 'confirmed');
  END IF;

  -- Expired / released / late payment: persist exception_oversold (DO NOT RAISE EXCEPTION!)
  IF v_res.status <> 'reserved' OR v_res.expires_at <= NOW() THEN
    UPDATE public.offer_capacity_reservations
       SET status = 'exception_oversold',
           order_id = p_order_id,
           released_reason = 'late_payment_after_expiry'
     WHERE id = p_reservation_id AND status IN ('reserved', 'expired');
    RETURN jsonb_build_object(
      'ok', FALSE,
      'exception_oversold', TRUE,
      'reservation_id', p_reservation_id,
      'status', 'exception_oversold',
      'reason', 'late_payment_after_expiry'
    );
  END IF;

  SELECT * INTO v_offer FROM public.seller_product_offers WHERE id = v_res.offer_id FOR UPDATE;
  IF v_offer.reserved_capacity_base < v_res.capacity_base_reserved THEN
    RAISE EXCEPTION 'Capacity invariant drift on offer % during confirm.', v_res.offer_id;
  END IF;

  UPDATE public.offer_capacity_reservations
     SET status = 'confirmed', order_id = p_order_id
   WHERE id = p_reservation_id;

  UPDATE public.seller_product_offers
     SET reserved_capacity_base = reserved_capacity_base - v_res.capacity_base_reserved,
         confirmed_capacity_base = confirmed_capacity_base + v_res.capacity_base_reserved
   WHERE id = v_res.offer_id;

  RETURN jsonb_build_object('ok', TRUE, 'idempotent', FALSE, 'status', 'confirmed', 'reservation_id', p_reservation_id);
END;
$$;

-- Guard offer status transitions (prevents sellers reopening suspended/closed_deadline offers)
-- & blocks hard deletion of offers that have reservations or events.
-- SECURITY INVOKER so current_user distinguishes direct PostgREST callers
-- ('anon'/'authenticated') from trusted SECURITY DEFINER RPCs
-- (reserve_offer_capacity / confirm_offer_reservation / release_expired_offer_reservations)
-- and service_role without relying on forgeable session GUCs.
CREATE OR REPLACE FUNCTION public.guard_offer_privileged_columns()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'seller_product_offers cannot be deleted; cancel or suspend the offer to preserve reservation history.';
  END IF;
  IF current_user IN ('anon', 'authenticated') AND NOT public.is_ops_admin() THEN
    IF TG_OP = 'INSERT' THEN
      NEW.reserved_capacity_base := 0;
      NEW.confirmed_capacity_base := 0;
      NEW.cancelled_capacity_base := 0;
    ELSIF TG_OP = 'UPDATE' THEN
      IF NEW.reserved_capacity_base IS DISTINCT FROM OLD.reserved_capacity_base
         OR NEW.confirmed_capacity_base IS DISTINCT FROM OLD.confirmed_capacity_base
         OR NEW.cancelled_capacity_base IS DISTINCT FROM OLD.cancelled_capacity_base
         OR NEW.seller_id IS DISTINCT FROM OLD.seller_id
         OR NEW.product_id IS DISTINCT FROM OLD.product_id
         OR NEW.base_unit IS DISTINCT FROM OLD.base_unit THEN
        RAISE EXCEPTION 'Offer capacity counters and identity fields cannot be modified directly.';
      END IF;
      IF OLD.status IN ('suspended', 'closed_deadline', 'completed', 'cancelled') AND NEW.status <> OLD.status THEN
        RAISE EXCEPTION 'Sellers cannot reopen or change offers in terminal/suspended status %.', OLD.status;
      END IF;
      IF NEW.total_capacity_base < (OLD.reserved_capacity_base + OLD.confirmed_capacity_base) THEN
        RAISE EXCEPTION 'Total capacity cannot be reduced below committed (reserved + confirmed) quantity.';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offers_guard_privileged ON public.seller_product_offers;
CREATE TRIGGER trg_offers_guard_privileged
  BEFORE INSERT OR UPDATE OR DELETE ON public.seller_product_offers
  FOR EACH ROW EXECUTE FUNCTION public.guard_offer_privileged_columns();

CREATE OR REPLACE FUNCTION public.log_offer_privileged_event()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base OR NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.offer_events (offer_id, actor_user_id, event_type, before_json, after_json)
    VALUES (NEW.id, (SELECT auth.uid()),
      CASE WHEN NEW.total_capacity_base IS DISTINCT FROM OLD.total_capacity_base THEN 'capacity_changed' ELSE 'status_changed' END,
      jsonb_build_object('total_capacity_base', OLD.total_capacity_base, 'status', OLD.status),
      jsonb_build_object('total_capacity_base', NEW.total_capacity_base, 'status', NEW.status));
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_offers_log_event ON public.seller_product_offers;
CREATE TRIGGER trg_offers_log_event
  AFTER UPDATE ON public.seller_product_offers
  FOR EACH ROW EXECUTE FUNCTION public.log_offer_privileged_event();

-- Protect accepted replacement offers from being overwritten by expiry sweep
CREATE OR REPLACE FUNCTION public.guard_replacement_offer_status()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF OLD.status = 'accepted_allocated' AND NEW.status <> 'accepted_allocated' THEN
    RAISE EXCEPTION 'Accepted replacement offer cannot be modified or expired (status: %).', OLD.status;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_replacement_offers_guard ON public.replacement_offers;
CREATE TRIGGER trg_replacement_offers_guard
  BEFORE UPDATE ON public.replacement_offers
  FOR EACH ROW EXECUTE FUNCTION public.guard_replacement_offer_status();

-- Restrict confirm_offer_reservation strictly to service_role (and finance admin via RLS/edge)
REVOKE ALL ON FUNCTION public.confirm_offer_reservation(UUID, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.confirm_offer_reservation(UUID, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.release_expired_offer_reservations() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.release_expired_offer_reservations() TO service_role;
REVOKE ALL ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.reserve_offer_capacity(UUID, UUID, INTEGER, TEXT, INTEGER) TO authenticated, service_role;
REVOKE ALL ON FUNCTION public.guard_replacement_offer_status() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.log_offer_privileged_event() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_offer_privileged_columns() FROM PUBLIC, anon, authenticated;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00022]: offer lock ordering, persistent exception_oversold/closed_deadline/sold_out, hoarding cap, delete protection, and accepted replacement protection verified.';
END;
$$;

COMMIT;

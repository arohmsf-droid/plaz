-- =============================================================================
-- PLAZ Rollback Script for Migration 00029 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops the cart checkout RPCs and restores previous cart_items_own RLS policy.
-- Does NOT delete orders, order_items, inventory reservations, or audit_logs.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.create_order_from_cart(UUID, TEXT, public.order_type, BOOLEAN, TEXT);
DROP FUNCTION IF EXISTS public.preview_cart_checkout(UUID, public.order_type);
DROP FUNCTION IF EXISTS public._compute_cart_checkout_plan(UUID, UUID, public.order_type);

DROP POLICY IF EXISTS cart_items_own ON public.cart_items;
CREATE POLICY cart_items_own ON public.cart_items
  FOR ALL
  TO public
  USING (
    EXISTS (
      SELECT 1
        FROM public.carts c
       WHERE c.id = cart_items.cart_id
         AND (c.customer_id = public.current_customer_id() OR public.is_admin())
    )
  );

DO $$
BEGIN
  IF to_regprocedure('public.create_order_from_cart(uuid,text,public.order_type,boolean,text)') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00029]: create_order_from_cart still exists.';
  END IF;
  RAISE NOTICE 'PASS [00029 rollback]: RPCs dropped and cart_items_own restored; existing orders and audit_logs preserved.';
END;
$$;

COMMIT;

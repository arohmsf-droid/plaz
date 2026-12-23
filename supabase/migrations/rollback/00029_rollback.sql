-- =============================================================================
-- PLAZ Rollback Script for Migration 00029 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Drops the cart/checkout RPCs and cart lock trigger, restores cart_items_own.
-- Does NOT delete orders, order_items, inventory reservations, or audit_logs.
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_cart_items_lock ON public.cart_items;
DROP FUNCTION IF EXISTS public.guard_cart_items_lock();

DROP FUNCTION IF EXISTS public.cart_add_item(UUID, INTEGER);
DROP FUNCTION IF EXISTS public.cart_update_item_qty(UUID, INTEGER);
DROP FUNCTION IF EXISTS public.cart_remove_item(UUID);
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
  IF to_regprocedure('public.create_order_from_cart(uuid,text,public.order_type,boolean,text)') IS NOT NULL
     OR to_regprocedure('public.cart_add_item(uuid,integer)') IS NOT NULL THEN
    RAISE EXCEPTION 'ROLLBACK FAIL [00029]: one or more RPCs still exist.';
  END IF;
  RAISE NOTICE 'PASS [00029 rollback]: RPCs and lock trigger dropped, cart_items_own restored; orders and audit_logs preserved.';
END;
$$;

COMMIT;

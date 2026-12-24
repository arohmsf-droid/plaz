-- =============================================================================
-- PLAZ Migration 00042: Inventory Movements, Atomic Adjustments & Batch Guards
-- Phase: F12.3 — Complete Product & Inventory Management (LOCAL ONLY)
--
-- Reuses existing public.products, public.inventory, public.product_batches,
-- public.review_product() (00028), and cart/checkout RPCs (00029–00040).
-- Zero changes to migrations 00001–00041.
-- =============================================================================

BEGIN;

-- 1. Immutable inventory movements ledger
CREATE TABLE IF NOT EXISTS public.inventory_movements (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  inventory_id    UUID REFERENCES public.inventory(id) ON DELETE SET NULL,
  product_id      UUID NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  seller_id       UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  batch_id        UUID REFERENCES public.product_batches(id) ON DELETE SET NULL,
  movement_type   TEXT NOT NULL CHECK (movement_type IN (
    'add', 'reduce', 'set', 'reserve', 'release', 'batch_add', 'batch_reduce', 'expire'
  )),
  quantity_delta  INTEGER NOT NULL,
  available_before INTEGER,
  available_after  INTEGER,
  reserved_before  INTEGER,
  reserved_after   INTEGER,
  reason          TEXT,
  actor_user_id   UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_inventory_movements_product
  ON public.inventory_movements (product_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_inventory_movements_seller
  ON public.inventory_movements (seller_id, created_at DESC);

ALTER TABLE public.inventory_movements ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.inventory_movements FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.inventory_movements TO authenticated;

DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.is_platform_admin()
    OR public.is_ops_admin()
  );

-- 2. Prevent authenticated sellers from directly modifying reserved_quantity
--    Uses SECURITY INVOKER so current_user = 'authenticated' for direct PostgREST
--    updates, while trusted SECURITY DEFINER order/fulfilment RPCs run as table owner.
CREATE OR REPLACE FUNCTION public.guard_inventory_reserved_quantity()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF current_user = 'authenticated' AND (SELECT auth.uid()) IS NOT NULL
     AND NOT (public.is_platform_admin() OR public.is_ops_admin()) THEN
    IF TG_OP = 'INSERT' AND NEW.reserved_quantity <> 0 THEN
      RAISE EXCEPTION 'Sellers cannot initialize non-zero reserved_quantity.'
        USING ERRCODE = '42501';
    ELSIF TG_OP = 'UPDATE' AND NEW.reserved_quantity IS DISTINCT FROM OLD.reserved_quantity THEN
      RAISE EXCEPTION 'reserved_quantity is managed exclusively by atomic order transactions.'
        USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.available_quantity < OLD.reserved_quantity THEN
      RAISE EXCEPTION 'Available quantity (%) cannot be reduced below active reserved quantity (%).',
        NEW.available_quantity, OLD.reserved_quantity
        USING ERRCODE = 'P0001';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_inventory_reserved_quantity() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_inventory_guard_reserved ON public.inventory;
CREATE TRIGGER trg_inventory_guard_reserved
  BEFORE INSERT OR UPDATE ON public.inventory
  FOR EACH ROW EXECUTE FUNCTION public.guard_inventory_reserved_quantity();

-- 3. Atomic seller inventory adjustment RPC
CREATE OR REPLACE FUNCTION public.seller_adjust_inventory(
  p_product_id          UUID,
  p_mode                TEXT,
  p_quantity            INTEGER,
  p_low_stock_threshold INTEGER DEFAULT NULL,
  p_reason              TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_seller_id  UUID;
  v_prod       public.products%ROWTYPE;
  v_inv        public.inventory%ROWTYPE;
  v_mode       TEXT := lower(btrim(COALESCE(p_mode, '')));
  v_reason     TEXT := NULLIF(btrim(COALESCE(p_reason, '')), '');
  v_before_av  INTEGER := 0;
  v_before_rs  INTEGER := 0;
  v_after_av   INTEGER;
  v_threshold  INTEGER;
  v_delta      INTEGER;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_product_id IS NULL THEN
    RAISE EXCEPTION 'Product ID is required.' USING ERRCODE = '22004';
  END IF;
  IF v_mode NOT IN ('add', 'reduce', 'set') THEN
    RAISE EXCEPTION 'Invalid mode "%". Allowed: add, reduce, set.', p_mode
      USING ERRCODE = '22023';
  END IF;
  IF p_quantity IS NULL OR p_quantity < 0 THEN
    RAISE EXCEPTION 'Quantity must be a non-negative integer.' USING ERRCODE = '22023';
  END IF;
  IF v_mode IN ('add', 'reduce') AND p_quantity = 0 THEN
    RAISE EXCEPTION 'Adjustment quantity must be greater than zero.' USING ERRCODE = '22023';
  END IF;
  IF p_low_stock_threshold IS NOT NULL AND p_low_stock_threshold < 0 THEN
    RAISE EXCEPTION 'Low stock threshold cannot be negative.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_prod FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found.' USING ERRCODE = 'P0002';
  END IF;

  v_seller_id := public.current_seller_id();
  IF NOT (
    (v_seller_id IS NOT NULL AND v_seller_id = v_prod.seller_id)
    OR public.is_platform_admin()
    OR public.is_ops_admin()
  ) THEN
    RAISE EXCEPTION 'Not authorised to modify inventory for this product.'
      USING ERRCODE = '42501';
  END IF;

  -- Lock or initialize inventory row atomically
  SELECT * INTO v_inv
    FROM public.inventory
   WHERE product_id = p_product_id
   FOR UPDATE;

  IF NOT FOUND THEN
    v_before_av := 0;
    v_before_rs := 0;
    v_threshold := COALESCE(p_low_stock_threshold, 5);
    IF v_mode = 'reduce' THEN
      RAISE EXCEPTION 'Cannot reduce stock below zero (current available: 0).'
        USING ERRCODE = 'P0001';
    END IF;
    v_after_av := p_quantity;
    INSERT INTO public.inventory (
      product_id, seller_id, available_quantity, reserved_quantity, low_stock_threshold
    ) VALUES (
      p_product_id, v_prod.seller_id, v_after_av, 0, v_threshold
    ) RETURNING * INTO v_inv;
  ELSE
    v_before_av := v_inv.available_quantity;
    v_before_rs := v_inv.reserved_quantity;
    v_threshold := COALESCE(p_low_stock_threshold, v_inv.low_stock_threshold);

    v_after_av := CASE v_mode
      WHEN 'add'    THEN v_before_av + p_quantity
      WHEN 'reduce' THEN v_before_av - p_quantity
      ELSE p_quantity
    END;

    IF v_after_av < 0 THEN
      RAISE EXCEPTION 'Insufficient available stock: cannot reduce % by %.', v_before_av, p_quantity
        USING ERRCODE = 'P0001';
    END IF;
    IF v_after_av < v_before_rs THEN
      RAISE EXCEPTION 'Available quantity (%) cannot be reduced below reserved quantity (%).',
        v_after_av, v_before_rs
        USING ERRCODE = 'P0001';
    END IF;

    UPDATE public.inventory
       SET available_quantity  = v_after_av,
           low_stock_threshold = v_threshold,
           updated_at          = NOW()
     WHERE id = v_inv.id
    RETURNING * INTO v_inv;
  END IF;

  v_delta := v_after_av - v_before_av;

  INSERT INTO public.inventory_movements (
    inventory_id, product_id, seller_id, movement_type, quantity_delta,
    available_before, available_after, reserved_before, reserved_after,
    reason, actor_user_id
  ) VALUES (
    v_inv.id, p_product_id, v_prod.seller_id, v_mode, v_delta,
    v_before_av, v_after_av, v_before_rs, v_inv.reserved_quantity,
    v_reason, v_actor
  );

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor, 'INVENTORY_ADJUST_' || upper(v_mode), 'inventory', v_inv.id::TEXT,
    jsonb_build_object('available_quantity', v_before_av, 'reserved_quantity', v_before_rs),
    jsonb_build_object('available_quantity', v_after_av, 'reserved_quantity', v_inv.reserved_quantity,
                       'low_stock_threshold', v_threshold, 'reason', v_reason)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'inventory_id', v_inv.id,
    'product_id', p_product_id,
    'mode', v_mode,
    'quantity_delta', v_delta,
    'available_quantity', v_inv.available_quantity,
    'reserved_quantity', v_inv.reserved_quantity,
    'net_available', GREATEST(0, v_inv.available_quantity - v_inv.reserved_quantity),
    'low_stock_threshold', v_inv.low_stock_threshold
  );
END;
$$;
REVOKE ALL ON FUNCTION public.seller_adjust_inventory(UUID, TEXT, INTEGER, INTEGER, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_adjust_inventory(UUID, TEXT, INTEGER, INTEGER, TEXT) TO authenticated;

-- 4. Atomic product batch & expiry management RPC
CREATE OR REPLACE FUNCTION public.seller_upsert_product_batch(
  p_product_id          UUID,
  p_batch_code          TEXT,
  p_total_quantity      INTEGER,
  p_available_quantity  INTEGER,
  p_manufactured_at     DATE DEFAULT NULL,
  p_harvested_at        DATE DEFAULT NULL,
  p_expires_at          DATE DEFAULT NULL,
  p_min_batch_order_qty INTEGER DEFAULT NULL,
  p_preorder_closes_at  TIMESTAMPTZ DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor     UUID := (SELECT auth.uid());
  v_seller_id UUID;
  v_prod      public.products%ROWTYPE;
  v_code      TEXT := upper(btrim(COALESCE(p_batch_code, '')));
  v_existing  public.product_batches%ROWTYPE;
  v_row       public.product_batches%ROWTYPE;
  v_before_av INTEGER := 0;
  v_mtype     TEXT;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF p_product_id IS NULL OR length(v_code) < 2 THEN
    RAISE EXCEPTION 'Product ID and batch code (min 2 chars) are required.' USING ERRCODE = '22023';
  END IF;
  IF p_total_quantity IS NULL OR p_total_quantity < 0
     OR p_available_quantity IS NULL OR p_available_quantity < 0
     OR p_available_quantity > p_total_quantity THEN
    RAISE EXCEPTION 'Invalid batch quantities: 0 <= available <= total required.' USING ERRCODE = '22023';
  END IF;
  IF p_expires_at IS NOT NULL AND p_expires_at < CURRENT_DATE AND p_available_quantity > 0 THEN
    RAISE EXCEPTION 'Expired batch (%) cannot have positive available quantity for sale.', p_expires_at
      USING ERRCODE = 'P0001';
  END IF;
  IF p_min_batch_order_qty IS NOT NULL AND p_min_batch_order_qty <= 0 THEN
    RAISE EXCEPTION 'Minimum batch order quantity must be positive.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_prod FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found.' USING ERRCODE = 'P0002';
  END IF;

  v_seller_id := public.current_seller_id();
  IF NOT (
    (v_seller_id IS NOT NULL AND v_seller_id = v_prod.seller_id)
    OR public.is_platform_admin()
    OR public.is_ops_admin()
  ) THEN
    RAISE EXCEPTION 'Not authorised to manage batches for this product.'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_existing
    FROM public.product_batches
   WHERE product_id = p_product_id AND batch_code = v_code
   FOR UPDATE;

  IF FOUND THEN
    v_before_av := v_existing.available_quantity;
    UPDATE public.product_batches
       SET manufactured_at     = p_manufactured_at,
           harvested_at        = p_harvested_at,
           expires_at          = p_expires_at,
           total_quantity      = p_total_quantity,
           available_quantity  = p_available_quantity,
           min_batch_order_qty = p_min_batch_order_qty,
           preorder_closes_at  = p_preorder_closes_at,
           updated_at          = NOW()
     WHERE id = v_existing.id
    RETURNING * INTO v_row;
  ELSE
    INSERT INTO public.product_batches (
      product_id, seller_id, batch_code, manufactured_at, harvested_at, expires_at,
      total_quantity, available_quantity, min_batch_order_qty, preorder_closes_at
    ) VALUES (
      p_product_id, v_prod.seller_id, v_code, p_manufactured_at, p_harvested_at, p_expires_at,
      p_total_quantity, p_available_quantity, p_min_batch_order_qty, p_preorder_closes_at
    ) RETURNING * INTO v_row;
  END IF;

  v_mtype := CASE
    WHEN p_expires_at IS NOT NULL AND p_expires_at < CURRENT_DATE THEN 'expire'
    WHEN p_available_quantity >= v_before_av THEN 'batch_add'
    ELSE 'batch_reduce'
  END;

  INSERT INTO public.inventory_movements (
    product_id, seller_id, batch_id, movement_type, quantity_delta,
    available_before, available_after, reason, actor_user_id
  ) VALUES (
    p_product_id, v_prod.seller_id, v_row.id, v_mtype, (p_available_quantity - v_before_av),
    v_before_av, p_available_quantity, 'Batch ' || v_code, v_actor
  );

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor, 'PRODUCT_BATCH_UPSERT', 'product_batches', v_row.id::TEXT,
    CASE WHEN v_existing.id IS NULL THEN NULL ELSE jsonb_build_object(
      'batch_code', v_existing.batch_code, 'available_quantity', v_existing.available_quantity,
      'expires_at', v_existing.expires_at
    ) END,
    jsonb_build_object(
      'batch_code', v_row.batch_code, 'total_quantity', v_row.total_quantity,
      'available_quantity', v_row.available_quantity, 'expires_at', v_row.expires_at
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'id', v_row.id,
    'product_id', v_row.product_id,
    'batch_code', v_row.batch_code,
    'total_quantity', v_row.total_quantity,
    'available_quantity', v_row.available_quantity,
    'expires_at', v_row.expires_at
  );
END;
$$;
REVOKE ALL ON FUNCTION public.seller_upsert_product_batch(UUID, TEXT, INTEGER, INTEGER, DATE, DATE, DATE, INTEGER, TIMESTAMPTZ) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_upsert_product_batch(UUID, TEXT, INTEGER, INTEGER, DATE, DATE, DATE, INTEGER, TIMESTAMPTZ) TO authenticated;

-- 5. Safe customer-visible non-expired batches RPC
CREATE OR REPLACE FUNCTION public.get_available_product_batches(p_product_id UUID)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'id', b.id,
    'batch_code', b.batch_code,
    'harvested_at', b.harvested_at,
    'manufactured_at', b.manufactured_at,
    'expires_at', b.expires_at,
    'available_quantity', b.available_quantity,
    'min_batch_order_qty', b.min_batch_order_qty,
    'preorder_closes_at', b.preorder_closes_at
  ) ORDER BY b.expires_at ASC NULLS LAST, b.created_at ASC), '[]'::jsonb)
  FROM public.product_batches b
  JOIN public.products p ON p.id = b.product_id
  WHERE b.product_id = p_product_id
    AND p.approval_status = 'approved'::public.verification_status
    AND p.is_active = TRUE
    AND b.available_quantity > 0
    AND (b.expires_at IS NULL OR b.expires_at >= CURRENT_DATE)
    AND (b.preorder_closes_at IS NULL OR b.preorder_closes_at > NOW());
$$;
REVOKE ALL ON FUNCTION public.get_available_product_batches(UUID) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.get_available_product_batches(UUID) TO anon, authenticated;

-- 6. Validate chk_products_approved_state_consistency if all existing rows pass
DO $$
DECLARE
  v_bad INT;
BEGIN
  SELECT COUNT(*) INTO v_bad
    FROM public.products
   WHERE approval_status = 'approved'::public.verification_status
     AND NOT (
       lifecycle_status IN ('published'::public.product_lifecycle_status, 'paused'::public.product_lifecycle_status)
       AND requires_rereview = FALSE
       AND approved_at IS NOT NULL
       AND approved_by IS NOT NULL
     );
  IF v_bad = 0 AND EXISTS (
    SELECT 1 FROM pg_constraint c
    JOIN pg_class t ON t.oid = c.conrelid
    JOIN pg_namespace n ON n.oid = t.relnamespace
    WHERE n.nspname = 'public'
      AND t.relname = 'products'
      AND c.conname = 'chk_products_approved_state_consistency'
      AND c.convalidated = FALSE
  ) THEN
    ALTER TABLE public.products VALIDATE CONSTRAINT chk_products_approved_state_consistency;
    RAISE NOTICE 'PASS [00042]: chk_products_approved_state_consistency validated.';
  ELSE
    RAISE NOTICE 'SKIP [00042]: chk_products_approved_state_consistency already valid, absent, or % legacy row(s) found.', v_bad;
  END IF;
END;
$$;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00042]: inventory_movements, seller_adjust_inventory, reserved_quantity guard, and batch RPCs created.';
END;
$$;

COMMIT;

-- =============================================================================
-- PLAZ Migration 00030: Seller Fulfilment & Acceptance Queue
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Scope:
--   - Additive per-item acceptance columns on public.order_items (preserves
--     original ordered quantity and financial snapshots intact).
--   - Atomic RPC: public.seller_respond_fulfilment_group()
--       * Accepts / Rejects / Partially Accepts a seller's fulfilment group
--       * Releases reserved_quantity atomically for rejected units
--       * Blocks duplicate responses (only 'pending' groups allowed)
--       * Emits in_app customer notification + immutable audit_logs entry
--   - Atomic RPC: public.admin_resolve_fulfilment_exception()
--       * Ops-admin exception tracking (recovery_in_progress / cancelled_refunded)
--       * Does NOT initiate live payments, refunds, or settlements.
-- =============================================================================

BEGIN;

ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS accepted_quantity INTEGER NULL,
  ADD COLUMN IF NOT EXISTS rejected_quantity INTEGER NULL,
  ADD COLUMN IF NOT EXISTS rejection_reason  TEXT NULL;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
     WHERE conname = 'chk_order_items_accepted_qty_bounds'
       AND conrelid = 'public.order_items'::regclass
  ) THEN
    ALTER TABLE public.order_items
      ADD CONSTRAINT chk_order_items_accepted_qty_bounds
      CHECK (
        (accepted_quantity IS NULL OR (accepted_quantity >= 0 AND accepted_quantity <= quantity))
        AND (rejected_quantity IS NULL OR (rejected_quantity >= 0 AND rejected_quantity <= quantity))
        AND (accepted_quantity IS NULL OR rejected_quantity IS NULL OR (accepted_quantity + rejected_quantity = quantity))
      );
  END IF;
END;
$$;

CREATE OR REPLACE FUNCTION public.seller_respond_fulfilment_group(
  p_group_id       UUID,
  p_decision       TEXT,
  p_reason         TEXT DEFAULT NULL,
  p_item_decisions JSONB DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor         UUID := (SELECT auth.uid());
  v_seller_id     UUID;
  v_decision      TEXT := lower(btrim(COALESCE(p_decision, '')));
  v_reason        TEXT := NULLIF(btrim(COALESCE(p_reason, '')), '');
  v_fg            public.order_fulfilment_groups%ROWTYPE;
  v_ord           public.orders%ROWTYPE;
  v_cust_user_id  UUID;
  v_item          RECORD;
  v_dec_map       JSONB := '{}'::jsonb;
  v_dec_el        JSONB;
  v_acc_qty       INTEGER;
  v_rej_qty       INTEGER;
  v_total_acc     INTEGER := 0;
  v_total_rej     INTEGER := 0;
  v_released_sum  INTEGER := 0;
  v_after_status  public.acceptance_status;
  v_item_status   public.order_status;
  v_audit_items   JSONB := '[]'::jsonb;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  v_seller_id := public.current_seller_id();
  IF v_seller_id IS NULL THEN
    RAISE EXCEPTION 'Authenticated seller profile not found.' USING ERRCODE = '42501';
  END IF;
  IF p_group_id IS NULL THEN
    RAISE EXCEPTION 'Fulfilment group ID is required.' USING ERRCODE = '22004';
  END IF;
  IF v_decision NOT IN ('accepted', 'rejected', 'partially_accepted') THEN
    RAISE EXCEPTION 'Invalid decision: %. Allowed: accepted, rejected, partially_accepted.', COALESCE(p_decision, '<null>')
      USING ERRCODE = '22023';
  END IF;
  IF v_decision IN ('rejected', 'partially_accepted') AND length(COALESCE(v_reason, '')) < 5 THEN
    RAISE EXCEPTION 'Reason (min 5 characters) is mandatory for %.', v_decision
      USING ERRCODE = '22023';
  END IF;

  -- Lock fulfilment group -> order -> order_items ASC -> inventory ASC
  SELECT * INTO v_fg
    FROM public.order_fulfilment_groups
   WHERE id = p_group_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fulfilment group not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_fg.seller_id <> v_seller_id THEN
    RAISE EXCEPTION 'Access denied: fulfilment group belongs to another seller.' USING ERRCODE = '42501';
  END IF;
  IF v_fg.acceptance_status <> 'pending'::public.acceptance_status THEN
    RAISE EXCEPTION 'Fulfilment group already processed (status: %).', v_fg.acceptance_status
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ord
    FROM public.orders
   WHERE id = v_fg.order_id
   FOR UPDATE;

  SELECT c.user_id INTO v_cust_user_id
    FROM public.customers c
   WHERE c.id = v_ord.customer_id;

  -- Lock seller's order items and inventory deterministically
  PERFORM 1
    FROM public.order_items oi
   WHERE oi.order_id = v_fg.order_id
     AND oi.seller_id = v_seller_id
   ORDER BY oi.product_id ASC, oi.id ASC
   FOR UPDATE;

  PERFORM 1
    FROM public.inventory inv
   WHERE inv.product_id IN (
     SELECT product_id FROM public.order_items
      WHERE order_id = v_fg.order_id AND seller_id = v_seller_id
   )
   ORDER BY inv.product_id ASC
   FOR UPDATE;

  IF v_decision = 'partially_accepted' THEN
    IF p_item_decisions IS NULL OR jsonb_typeof(p_item_decisions) <> 'array' THEN
      RAISE EXCEPTION 'p_item_decisions array is required for partially_accepted.' USING ERRCODE = '22023';
    END IF;
    FOR v_dec_el IN SELECT * FROM jsonb_array_elements(p_item_decisions)
    LOOP
      IF (v_dec_el->>'order_item_id') IS NULL OR (v_dec_el->>'accepted_quantity') IS NULL THEN
        RAISE EXCEPTION 'Each item decision must include order_item_id and accepted_quantity.' USING ERRCODE = '22023';
      END IF;
      v_dec_map := jsonb_set(
        v_dec_map,
        ARRAY[v_dec_el->>'order_item_id'],
        to_jsonb((v_dec_el->>'accepted_quantity')::INTEGER),
        TRUE
      );
    END LOOP;
  END IF;

  FOR v_item IN
    SELECT * FROM public.order_items
     WHERE order_id = v_fg.order_id
       AND seller_id = v_seller_id
     ORDER BY product_id ASC, id ASC
  LOOP
    IF v_decision = 'accepted' THEN
      v_acc_qty := v_item.quantity;
      v_rej_qty := 0;
    ELSIF v_decision = 'rejected' THEN
      v_acc_qty := 0;
      v_rej_qty := v_item.quantity;
    ELSE
      IF NOT (v_dec_map ? v_item.id::TEXT) THEN
        RAISE EXCEPTION 'Missing item decision for order_item_id %.', v_item.id USING ERRCODE = '22023';
      END IF;
      v_acc_qty := (v_dec_map->>v_item.id::TEXT)::INTEGER;
      IF v_acc_qty < 0 OR v_acc_qty > v_item.quantity THEN
        RAISE EXCEPTION 'Accepted quantity (%) out of bounds [0, %] for item %.', v_acc_qty, v_item.quantity, v_item.id
          USING ERRCODE = '22023';
      END IF;
      v_rej_qty := v_item.quantity - v_acc_qty;
    END IF;

    v_total_acc := v_total_acc + v_acc_qty;
    v_total_rej := v_total_rej + v_rej_qty;
    v_item_status := CASE WHEN v_acc_qty > 0 THEN 'seller_preparing'::public.order_status ELSE 'cancelled'::public.order_status END;

    UPDATE public.order_items
       SET accepted_quantity = v_acc_qty,
           rejected_quantity = v_rej_qty,
           rejection_reason  = CASE WHEN v_rej_qty > 0 THEN v_reason ELSE NULL END,
           fulfilment_status = v_item_status
     WHERE id = v_item.id;

    -- Release reserved inventory atomically for rejected units (never negative)
    IF v_rej_qty > 0 THEN
      UPDATE public.inventory
         SET reserved_quantity = GREATEST(0, reserved_quantity - v_rej_qty)
       WHERE product_id = v_item.product_id
         AND seller_id = v_seller_id;
      v_released_sum := v_released_sum + v_rej_qty;
    END IF;

    v_audit_items := v_audit_items || jsonb_build_array(
      jsonb_build_object(
        'order_item_id', v_item.id,
        'product_id', v_item.product_id,
        'ordered_quantity', v_item.quantity,
        'accepted_quantity', v_acc_qty,
        'rejected_quantity', v_rej_qty,
        'fulfilment_status', v_item_status
      )
    );
  END LOOP;

  IF v_decision = 'partially_accepted' AND (v_total_acc = 0 OR v_total_rej = 0) THEN
    RAISE EXCEPTION 'Partially accepted requires at least 1 accepted unit and at least 1 rejected unit.'
      USING ERRCODE = '22023';
  END IF;

  v_after_status := v_decision::public.acceptance_status;

  UPDATE public.order_fulfilment_groups
     SET acceptance_status   = v_after_status,
         accepted_at         = CASE WHEN v_decision IN ('accepted', 'partially_accepted') THEN NOW() ELSE accepted_at END,
         rejected_reason     = CASE WHEN v_decision IN ('rejected', 'partially_accepted') THEN v_reason ELSE NULL END,
         recovery_started_at = CASE WHEN v_decision IN ('rejected', 'partially_accepted') THEN NOW() ELSE recovery_started_at END
   WHERE id = v_fg.id;

  -- In-app customer notification (no external paid SMS/email spend)
  IF v_cust_user_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_user_id,
      'in_app',
      CASE v_decision
        WHEN 'accepted' THEN 'Order accepted by seller'
        WHEN 'partially_accepted' THEN 'Order partially accepted by seller'
        ELSE 'Seller could not fulfil order'
      END,
      CASE v_decision
        WHEN 'accepted' THEN format('Order %s has been accepted and is being prepared.', v_ord.order_number)
        WHEN 'partially_accepted' THEN format('Order %s was partially accepted (%s accepted, %s unavailable). Reason: %s', v_ord.order_number, v_total_acc, v_total_rej, v_reason)
        ELSE format('Order %s could not be fulfilled by the seller. Reason: %s', v_ord.order_number, v_reason)
      END,
      jsonb_build_object(
        'order_id', v_ord.id,
        'order_number', v_ord.order_number,
        'fulfilment_group_id', v_fg.id,
        'decision', v_decision,
        'accepted_units', v_total_acc,
        'rejected_units', v_total_rej
      )
    );
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor,
    'FULFILMENT_GROUP_' || upper(v_decision),
    'order_fulfilment_groups',
    v_fg.id::TEXT,
    jsonb_build_object('acceptance_status', v_fg.acceptance_status, 'order_id', v_fg.order_id),
    jsonb_build_object(
      'acceptance_status', v_after_status,
      'order_id', v_fg.order_id,
      'reason', v_reason,
      'accepted_units', v_total_acc,
      'rejected_units', v_total_rej,
      'inventory_released_units', v_released_sum,
      'items', v_audit_items
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'fulfilment_group_id', v_fg.id,
    'order_id', v_fg.order_id,
    'acceptance_status', v_after_status,
    'accepted_units', v_total_acc,
    'rejected_units', v_total_rej,
    'inventory_released_units', v_released_sum
  );
END;
$$;
REVOKE ALL ON FUNCTION public.seller_respond_fulfilment_group(UUID, TEXT, TEXT, JSONB) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.seller_respond_fulfilment_group(UUID, TEXT, TEXT, JSONB) TO authenticated;

CREATE OR REPLACE FUNCTION public.admin_resolve_fulfilment_exception(
  p_group_id UUID,
  p_decision TEXT,
  p_reason   TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor        UUID := (SELECT auth.uid());
  v_decision     TEXT := lower(btrim(COALESCE(p_decision, '')));
  v_reason       TEXT := NULLIF(btrim(COALESCE(p_reason, '')), '');
  v_fg           public.order_fulfilment_groups%ROWTYPE;
  v_cust_user_id UUID;
BEGIN
  IF v_actor IS NULL OR NOT public.is_ops_admin() THEN
    RAISE EXCEPTION 'Only authorised ops admins may resolve fulfilment exceptions.' USING ERRCODE = '42501';
  END IF;
  IF v_decision NOT IN ('recovery_in_progress', 'cancelled_refunded') THEN
    RAISE EXCEPTION 'Invalid exception decision: %. Allowed: recovery_in_progress, cancelled_refunded.', COALESCE(p_decision, '<null>')
      USING ERRCODE = '22023';
  END IF;
  IF length(COALESCE(v_reason, '')) < 5 THEN
    RAISE EXCEPTION 'Resolution reason (min 5 characters) is mandatory.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_fg
    FROM public.order_fulfilment_groups
   WHERE id = p_group_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Fulfilment group not found.' USING ERRCODE = 'P0002';
  END IF;
  IF v_fg.acceptance_status NOT IN ('rejected'::public.acceptance_status, 'partially_accepted'::public.acceptance_status, 'overdue'::public.acceptance_status, 'recovery_in_progress'::public.acceptance_status) THEN
    RAISE EXCEPTION 'Fulfilment group is not in an exception state (current: %).', v_fg.acceptance_status
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.order_fulfilment_groups
     SET acceptance_status    = v_decision::public.acceptance_status,
         rejected_reason      = v_reason,
         recovery_resolved_at = CASE WHEN v_decision = 'cancelled_refunded' THEN NOW() ELSE recovery_resolved_at END
   WHERE id = v_fg.id;

  SELECT c.user_id INTO v_cust_user_id
    FROM public.orders o
    JOIN public.customers c ON c.id = o.customer_id
   WHERE o.id = v_fg.order_id;

  IF v_cust_user_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_user_id,
      'in_app',
      'Order fulfilment exception updated',
      format('Operations updated your order fulfilment status to %s. Note: %s', v_decision, v_reason),
      jsonb_build_object('order_id', v_fg.order_id, 'fulfilment_group_id', v_fg.id, 'decision', v_decision)
    );
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor,
    'FULFILMENT_EXCEPTION_RESOLVED',
    'order_fulfilment_groups',
    v_fg.id::TEXT,
    jsonb_build_object('acceptance_status', v_fg.acceptance_status),
    jsonb_build_object('acceptance_status', v_decision, 'reason', v_reason)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'fulfilment_group_id', v_fg.id,
    'acceptance_status', v_decision
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_resolve_fulfilment_exception(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_resolve_fulfilment_exception(UUID, TEXT, TEXT) TO authenticated;

DO $$
BEGIN
  IF to_regprocedure('public.seller_respond_fulfilment_group(uuid,text,text,jsonb)') IS NULL
     OR to_regprocedure('public.admin_resolve_fulfilment_exception(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00030]: fulfilment RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00030]: seller fulfilment acceptance RPCs, item quantity columns, and admin exception tracking created.';
END;
$$;

COMMIT;

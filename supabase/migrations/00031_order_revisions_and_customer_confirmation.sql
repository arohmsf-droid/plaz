-- =============================================================================
-- PLAZ Migration 00031: Immutable Order Revisions & Customer Partial Confirmation
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Preserves original orders / order_items financial snapshots intact.
-- Blocks payment creation until all seller fulfilment decisions complete AND
-- (when any units were rejected) the customer explicitly accepts the latest
-- immutable revision.
-- Zero payment capture, refund, wallet credit, or settlement side effects.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.order_revisions (
  id                          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id                    UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  revision_number             INTEGER NOT NULL CHECK (revision_number > 0),
  status                      TEXT NOT NULL CHECK (
                                status IN (
                                  'awaiting_customer',
                                  'accepted',
                                  'cancelled',
                                  'superseded',
                                  'auto_cancelled_all_rejected'
                                )
                              ),
  revised_subtotal_inr        NUMERIC(12, 2) NOT NULL CHECK (revised_subtotal_inr >= 0),
  revised_tax_inr             NUMERIC(12, 2) NOT NULL CHECK (revised_tax_inr >= 0),
  revised_platform_fee_inr    NUMERIC(12, 2) NOT NULL CHECK (revised_platform_fee_inr >= 0),
  revised_delivery_charge_inr NUMERIC(12, 2) NOT NULL CHECK (revised_delivery_charge_inr >= 0),
  revised_grand_total_inr     NUMERIC(12, 2) NOT NULL CHECK (revised_grand_total_inr >= 0),
  accepted_units              INTEGER NOT NULL CHECK (accepted_units >= 0),
  rejected_units              INTEGER NOT NULL CHECK (rejected_units >= 0),
  items_snapshot_json         JSONB NOT NULL,
  seller_groups_snapshot_json JSONB NOT NULL,
  customer_decided_at         TIMESTAMPTZ NULL,
  customer_decided_by         UUID NULL REFERENCES public.users(id) ON DELETE SET NULL,
  customer_note               TEXT NULL,
  created_at                  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_order_revisions_num UNIQUE (order_id, revision_number),
  CONSTRAINT chk_order_revisions_grand_total CHECK (
    revised_grand_total_inr = round(
      revised_subtotal_inr + revised_tax_inr + revised_platform_fee_inr + revised_delivery_charge_inr,
      2
    )
  )
);

ALTER TABLE public.order_revisions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.order_revisions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.order_revisions TO authenticated;

DROP POLICY IF EXISTS order_revisions_read ON public.order_revisions;
CREATE POLICY order_revisions_read ON public.order_revisions
  FOR SELECT
  TO authenticated
  USING (
    public.customer_owns_order(order_id)
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent'::public.plaz_role)
  );

-- 1. Build consolidated immutable revision once ALL seller groups have decided
CREATE OR REPLACE FUNCTION public.build_order_revision_if_ready(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor        UUID := (SELECT auth.uid());
  v_ord          public.orders%ROWTYPE;
  v_cust_user_id UUID;
  v_pending_cnt  INT := 0;
  v_total_acc    INT := 0;
  v_total_rej    INT := 0;
  v_rev_sub      NUMERIC(12, 2) := 0;
  v_rev_tax      NUMERIC(12, 2) := 0;
  v_rev_fee      NUMERIC(12, 2) := 0;
  v_rev_del      NUMERIC(12, 2) := 0;
  v_rev_total    NUMERIC(12, 2) := 0;
  v_items_json   JSONB := '[]'::jsonb;
  v_groups_json  JSONB := '[]'::jsonb;
  v_next_num     INT;
  v_rev_id       UUID;
  v_rev_status   TEXT;
  v_fee_rule     public.platform_fees%ROWTYPE;
  v_grec         RECORD;
  v_irec         RECORD;
  v_acc_q        INT;
  v_rej_q        INT;
  v_line_sub     NUMERIC(12, 2);
  v_line_tax     NUMERIC(12, 2);
  v_group_del    NUMERIC(12, 2);
  v_orig_del     NUMERIC(12, 2);
  v_quote        JSONB;
  v_existing     public.order_revisions%ROWTYPE;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
  END IF;

  IF NOT (
    public.customer_owns_order(p_order_id)
    OR public.is_ops_admin()
    OR public.seller_has_order(p_order_id)
  ) THEN
    RAISE EXCEPTION 'Access denied.' USING ERRCODE = '42501';
  END IF;

  SELECT c.user_id INTO v_cust_user_id
    FROM public.customers c
   WHERE c.id = v_ord.customer_id;

  -- Lock all fulfilment groups for this order
  PERFORM 1
    FROM public.order_fulfilment_groups
   WHERE order_id = p_order_id
   ORDER BY seller_id ASC, id ASC
   FOR UPDATE;

  SELECT COUNT(*) INTO v_pending_cnt
    FROM public.order_fulfilment_groups
   WHERE order_id = p_order_id
     AND acceptance_status = 'pending'::public.acceptance_status;

  IF v_pending_cnt > 0 THEN
    RETURN jsonb_build_object(
      'ok', FALSE,
      'reason', 'awaiting_seller_decisions',
      'pending_groups', v_pending_cnt,
      'payment_allowed', FALSE
    );
  END IF;

  -- Snapshot items using accepted_quantity / rejected_quantity
  FOR v_irec IN
    SELECT
      oi.id AS order_item_id,
      oi.product_id,
      oi.seller_id,
      oi.product_name_snapshot,
      oi.quantity,
      COALESCE(oi.accepted_quantity, CASE WHEN oi.fulfilment_status = 'cancelled' THEN 0 ELSE oi.quantity END) AS acc_qty,
      COALESCE(oi.rejected_quantity, CASE WHEN oi.fulfilment_status = 'cancelled' THEN oi.quantity ELSE 0 END) AS rej_qty,
      oi.unit_price_inr,
      p.tax_rate_percent,
      p.net_weight_kg,
      p.requires_cold_chain
    FROM public.order_items oi
    JOIN public.products p ON p.id = oi.product_id
    WHERE oi.order_id = p_order_id
    ORDER BY oi.seller_id ASC, oi.product_id ASC, oi.id ASC
  LOOP
    v_acc_q := GREATEST(0, v_irec.acc_qty);
    v_rej_q := GREATEST(0, v_irec.rej_qty);
    v_line_sub := round(v_irec.unit_price_inr * v_acc_q, 2);
    v_line_tax := round((v_line_sub * v_irec.tax_rate_percent) / 100.0, 2);

    v_total_acc := v_total_acc + v_acc_q;
    v_total_rej := v_total_rej + v_rej_q;
    v_rev_sub := round(v_rev_sub + v_line_sub, 2);
    v_rev_tax := round(v_rev_tax + v_line_tax, 2);

    v_items_json := v_items_json || jsonb_build_array(
      jsonb_build_object(
        'order_item_id', v_irec.order_item_id,
        'product_id', v_irec.product_id,
        'seller_id', v_irec.seller_id,
        'product_name', v_irec.product_name_snapshot,
        'ordered_quantity', v_irec.quantity,
        'accepted_quantity', v_acc_q,
        'rejected_quantity', v_rej_q,
        'unit_price_inr', v_irec.unit_price_inr,
        'tax_rate_percent', v_irec.tax_rate_percent,
        'revised_line_subtotal_inr', v_line_sub,
        'revised_tax_inr', v_line_tax
      )
    );
  END LOOP;

  -- If zero units were rejected, no revision required and payment is allowed at original total
  IF v_total_rej = 0 THEN
    RETURN jsonb_build_object(
      'ok', TRUE,
      'revision_required', FALSE,
      'payment_allowed', TRUE,
      'payable_amount_inr', v_ord.grand_total_inr
    );
  END IF;

  -- Recalculate delivery per seller group for accepted weight (never above original snapshot charge)
  FOR v_grec IN
    SELECT
      fg.id AS group_id,
      fg.seller_id,
      fg.acceptance_status,
      COALESCE(SUM(p.net_weight_kg * COALESCE(oi.accepted_quantity, CASE WHEN oi.fulfilment_status = 'cancelled' THEN 0 ELSE oi.quantity END)), 0) AS acc_weight_kg,
      bool_or(p.requires_cold_chain AND COALESCE(oi.accepted_quantity, CASE WHEN oi.fulfilment_status = 'cancelled' THEN 0 ELSE oi.quantity END) > 0) AS requires_cold_chain,
      s.city AS seller_city,
      s.state AS seller_state
    FROM public.order_fulfilment_groups fg
    JOIN public.sellers s ON s.id = fg.seller_id
    LEFT JOIN public.order_items oi ON oi.order_id = fg.order_id AND oi.seller_id = fg.seller_id
    LEFT JOIN public.products p ON p.id = oi.product_id
    WHERE fg.order_id = p_order_id
    GROUP BY fg.id, fg.seller_id, fg.acceptance_status, s.city, s.state
    ORDER BY fg.seller_id ASC
  LOOP
    v_group_del := 0;
    IF v_grec.acc_weight_kg > 0 THEN
      -- Find original customer delivery charge for this seller group if present
      SELECT COALESCE((sg->>'customer_delivery_charge_inr')::NUMERIC, v_ord.customer_delivery_charge_inr)
        INTO v_orig_del
        FROM jsonb_array_elements(COALESCE(v_ord.commission_snapshot_json->'seller_groups', '[]'::jsonb)) sg
       WHERE sg->>'seller_id' = v_grec.seller_id::TEXT
       LIMIT 1;
      v_orig_del := COALESCE(v_orig_del, v_ord.customer_delivery_charge_inr);

      DECLARE
        v_scope public.delivery_scope;
      BEGIN
        IF lower(btrim(COALESCE(v_grec.seller_state, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'state', ''))) THEN
          v_scope := 'interstate'::public.delivery_scope;
        ELSIF lower(btrim(COALESCE(v_grec.seller_city, ''))) <> lower(btrim(COALESCE(v_ord.delivery_address_snapshot->>'city', ''))) THEN
          v_scope := 'same_state'::public.delivery_scope;
        ELSE
          v_scope := 'same_city'::public.delivery_scope;
        END IF;

        v_quote := public.calculate_delivery_quote(
          v_scope, NULL, round(v_grec.acc_weight_kg, 3), NULL, NULL, NULL, 0, COALESCE(v_grec.requires_cold_chain, FALSE)
        );
        v_group_del := LEAST(v_orig_del, round((v_quote->>'customer_delivery_charge_inr')::NUMERIC, 2));

        v_groups_json := v_groups_json || jsonb_build_array(
          jsonb_build_object(
            'fulfilment_group_id', v_grec.group_id,
            'seller_id', v_grec.seller_id,
            'acceptance_status', v_grec.acceptance_status,
            'scope', v_scope,
            'accepted_weight_kg', round(v_grec.acc_weight_kg, 3),
            'revised_delivery_charge_inr', v_group_del
          )
        );
      END;
    ELSE
      v_groups_json := v_groups_json || jsonb_build_array(
        jsonb_build_object(
          'fulfilment_group_id', v_grec.group_id,
          'seller_id', v_grec.seller_id,
          'acceptance_status', v_grec.acceptance_status,
          'accepted_weight_kg', 0,
          'revised_delivery_charge_inr', 0
        )
      );
    END IF;
    v_rev_del := round(v_rev_del + v_group_del, 2);
  END LOOP;

  -- Platform fee: 0 if all items rejected; otherwise active rule (fixed kept / % recalculated; fallback original snapshot)
  IF v_total_acc = 0 THEN
    v_rev_fee := 0;
  ELSE
    SELECT * INTO v_fee_rule
      FROM public.platform_fees pf
     WHERE pf.target = 'customer'::public.fee_target
       AND pf.is_active = TRUE
       AND pf.effective_from <= NOW()
       AND (pf.effective_until IS NULL OR pf.effective_until > NOW())
     ORDER BY (pf.category_id IS NULL) DESC, pf.effective_from DESC
     LIMIT 1;
    IF FOUND THEN
      v_rev_fee := CASE
        WHEN v_fee_rule.fee_type = 'fixed'::public.fee_type THEN v_fee_rule.value
        ELSE (v_rev_sub * v_fee_rule.value) / 100.0
      END;
      v_rev_fee := GREATEST(v_rev_fee, v_fee_rule.min_fee_inr);
      IF v_fee_rule.max_fee_inr IS NOT NULL THEN
        v_rev_fee := LEAST(v_rev_fee, v_fee_rule.max_fee_inr);
      END IF;
      v_rev_fee := round(v_rev_fee, 2);
    ELSE
      v_rev_fee := v_ord.customer_platform_fee_inr;
    END IF;
  END IF;

  v_rev_total := round(v_rev_sub + v_rev_tax + v_rev_fee + v_rev_del, 2);
  v_rev_status := CASE WHEN v_total_acc = 0 THEN 'auto_cancelled_all_rejected' ELSE 'awaiting_customer' END;

  -- Idempotency: return existing latest revision if snapshot matches
  SELECT * INTO v_existing
    FROM public.order_revisions
   WHERE order_id = p_order_id
   ORDER BY revision_number DESC
   LIMIT 1;

  IF FOUND AND v_existing.status IN ('awaiting_customer', 'accepted', 'auto_cancelled_all_rejected')
     AND v_existing.items_snapshot_json = v_items_json
     AND v_existing.revised_grand_total_inr = v_rev_total THEN
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'revision_required', TRUE,
      'revision_id', v_existing.id,
      'revision_number', v_existing.revision_number,
      'status', v_existing.status,
      'revised_grand_total_inr', v_existing.revised_grand_total_inr,
      'payment_allowed', (v_existing.status = 'accepted')
    );
  END IF;

  UPDATE public.order_revisions
     SET status = 'superseded'
   WHERE order_id = p_order_id
     AND status = 'awaiting_customer';

  SELECT COALESCE(MAX(revision_number), 0) + 1 INTO v_next_num
    FROM public.order_revisions
   WHERE order_id = p_order_id;

  INSERT INTO public.order_revisions (
    order_id, revision_number, status,
    revised_subtotal_inr, revised_tax_inr, revised_platform_fee_inr,
    revised_delivery_charge_inr, revised_grand_total_inr,
    accepted_units, rejected_units,
    items_snapshot_json, seller_groups_snapshot_json
  ) VALUES (
    p_order_id, v_next_num, v_rev_status,
    v_rev_sub, v_rev_tax, v_rev_fee,
    v_rev_del, v_rev_total,
    v_total_acc, v_total_rej,
    v_items_json, v_groups_json
  ) RETURNING id INTO v_rev_id;

  IF v_total_acc = 0 THEN
    UPDATE public.orders
       SET status = 'cancelled'::public.order_status,
           cancelled_at = COALESCE(cancelled_at, NOW())
     WHERE id = p_order_id
       AND status = 'pending_payment'::public.order_status;
  END IF;

  IF v_cust_user_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, channel, title, body, data_json)
    VALUES (
      v_cust_user_id,
      'in_app',
      CASE WHEN v_total_acc = 0 THEN 'Order cancelled (all items unavailable)' ELSE 'Action required: Confirm revised order' END,
      CASE WHEN v_total_acc = 0
        THEN format('All items in order %s were unavailable. No payment will be requested.', v_ord.order_number)
        ELSE format('Order %s has a revised total of ₹%s (%s accepted, %s unavailable). Please accept or cancel.', v_ord.order_number, v_rev_total, v_total_acc, v_total_rej)
      END,
      jsonb_build_object('order_id', p_order_id, 'revision_id', v_rev_id, 'revision_number', v_next_num, 'status', v_rev_status)
    );
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, after_state
  ) VALUES (
    v_actor,
    'ORDER_REVISION_CREATED',
    'order_revisions',
    v_rev_id::TEXT,
    jsonb_build_object(
      'order_id', p_order_id,
      'revision_number', v_next_num,
      'status', v_rev_status,
      'revised_subtotal_inr', v_rev_sub,
      'revised_tax_inr', v_rev_tax,
      'revised_platform_fee_inr', v_rev_fee,
      'revised_delivery_charge_inr', v_rev_del,
      'revised_grand_total_inr', v_rev_total,
      'accepted_units', v_total_acc,
      'rejected_units', v_total_rej
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'revision_required', TRUE,
    'revision_id', v_rev_id,
    'revision_number', v_next_num,
    'status', v_rev_status,
    'revised_grand_total_inr', v_rev_total,
    'payment_allowed', FALSE
  );
END;
$$;
REVOKE ALL ON FUNCTION public.build_order_revision_if_ready(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.build_order_revision_if_ready(UUID) TO authenticated;

-- 2. Customer responds to the latest awaiting_customer revision
CREATE OR REPLACE FUNCTION public.customer_respond_order_revision(
  p_revision_id UUID,
  p_decision    TEXT,
  p_note        TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor        UUID := (SELECT auth.uid());
  v_decision     TEXT := lower(btrim(COALESCE(p_decision, '')));
  v_note         TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_rev          public.order_revisions%ROWTYPE;
  v_ord          public.orders%ROWTYPE;
  v_latest_num   INT;
  v_released_sum INT := 0;
  v_item         RECORD;
  v_seller_u     UUID;
BEGIN
  IF v_actor IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;
  IF v_decision NOT IN ('accept', 'cancel') THEN
    RAISE EXCEPTION 'Invalid decision: %. Allowed: accept, cancel.', COALESCE(p_decision, '<null>') USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_rev FROM public.order_revisions WHERE id = p_revision_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order revision not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_ord FROM public.orders WHERE id = v_rev.order_id FOR UPDATE;
  IF NOT public.customer_owns_order(v_rev.order_id) THEN
    RAISE EXCEPTION 'Access denied: order belongs to another customer.' USING ERRCODE = '42501';
  END IF;

  SELECT MAX(revision_number) INTO v_latest_num
    FROM public.order_revisions
   WHERE order_id = v_rev.order_id;

  IF v_rev.revision_number <> v_latest_num THEN
    RAISE EXCEPTION 'Stale revision: please review the latest order revision (%).', v_latest_num USING ERRCODE = '22023';
  END IF;
  IF v_rev.status <> 'awaiting_customer' THEN
    RAISE EXCEPTION 'Order revision already decided (status: %).', v_rev.status USING ERRCODE = '22023';
  END IF;

  IF v_decision = 'accept' THEN
    UPDATE public.order_revisions
       SET status = 'accepted',
           customer_decided_at = NOW(),
           customer_decided_by = v_actor,
           customer_note = v_note
     WHERE id = v_rev.id;

    INSERT INTO public.audit_logs (
      actor_user_id, action, entity_table, entity_id, before_state, after_state
    ) VALUES (
      v_actor, 'ORDER_REVISION_ACCEPTED', 'order_revisions', v_rev.id::TEXT,
      jsonb_build_object('status', 'awaiting_customer'),
      jsonb_build_object('status', 'accepted', 'order_id', v_rev.order_id, 'revised_grand_total_inr', v_rev.revised_grand_total_inr)
    );

    RETURN jsonb_build_object(
      'ok', TRUE,
      'revision_id', v_rev.id,
      'status', 'accepted',
      'payable_amount_inr', v_rev.revised_grand_total_inr,
      'inventory_released_units', 0
    );
  ELSE
    -- Lock items and inventory deterministically before releasing remaining stock
    PERFORM 1
      FROM public.order_items
     WHERE order_id = v_rev.order_id
     ORDER BY product_id ASC, id ASC
     FOR UPDATE;

    PERFORM 1
      FROM public.inventory inv
     WHERE inv.product_id IN (SELECT product_id FROM public.order_items WHERE order_id = v_rev.order_id)
     ORDER BY inv.product_id ASC
     FOR UPDATE;

    FOR v_item IN
      SELECT * FROM public.order_items
       WHERE order_id = v_rev.order_id
         AND fulfilment_status <> 'cancelled'::public.order_status
       ORDER BY product_id ASC, id ASC
    LOOP
      DECLARE
        v_rem_qty INT := COALESCE(v_item.accepted_quantity, v_item.quantity);
      BEGIN
        IF v_rem_qty > 0 THEN
          UPDATE public.inventory
             SET reserved_quantity = GREATEST(0, reserved_quantity - v_rem_qty)
           WHERE product_id = v_item.product_id
             AND seller_id = v_item.seller_id;
          v_released_sum := v_released_sum + v_rem_qty;
        END IF;

        UPDATE public.order_items
           SET fulfilment_status = 'cancelled'::public.order_status,
               rejection_reason  = COALESCE(v_note, 'Cancelled by customer after partial acceptance')
         WHERE id = v_item.id;
      END;
    END LOOP;

    UPDATE public.order_fulfilment_groups
       SET acceptance_status = 'cancelled_refunded'::public.acceptance_status,
           recovery_resolved_at = NOW()
     WHERE order_id = v_rev.order_id;

    UPDATE public.orders
       SET status = 'cancelled'::public.order_status,
           cancelled_at = NOW()
     WHERE id = v_rev.order_id;

    UPDATE public.order_revisions
       SET status = 'cancelled',
           customer_decided_at = NOW(),
           customer_decided_by = v_actor,
           customer_note = v_note
     WHERE id = v_rev.id;

    -- Notify affected sellers in-app
    FOR v_seller_u IN
      SELECT DISTINCT s.user_id
        FROM public.order_fulfilment_groups fg
        JOIN public.sellers s ON s.id = fg.seller_id
       WHERE fg.order_id = v_rev.order_id
    LOOP
      INSERT INTO public.notifications (user_id, channel, title, body, data_json)
      VALUES (
        v_seller_u, 'in_app', 'Customer cancelled revised order',
        format('Customer cancelled order %s after partial acceptance. Reserved stock has been released.', v_ord.order_number),
        jsonb_build_object('order_id', v_rev.order_id, 'revision_id', v_rev.id)
      );
    END LOOP;

    INSERT INTO public.audit_logs (
      actor_user_id, action, entity_table, entity_id, before_state, after_state
    ) VALUES (
      v_actor, 'ORDER_REVISION_CANCELLED', 'order_revisions', v_rev.id::TEXT,
      jsonb_build_object('status', 'awaiting_customer'),
      jsonb_build_object('status', 'cancelled', 'order_id', v_rev.order_id, 'inventory_released_units', v_released_sum)
    );

    RETURN jsonb_build_object(
      'ok', TRUE,
      'revision_id', v_rev.id,
      'status', 'cancelled',
      'inventory_released_units', v_released_sum
    );
  END IF;
END;
$$;
REVOKE ALL ON FUNCTION public.customer_respond_order_revision(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.customer_respond_order_revision(UUID, TEXT, TEXT) TO authenticated;

-- 3. Authoritative payment-eligibility gate (called by payments-create-order)
CREATE OR REPLACE FUNCTION public.is_order_payment_allowed(p_order_id UUID)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ord         public.orders%ROWTYPE;
  v_pending_cnt INT := 0;
  v_rej_cnt     INT := 0;
  v_rev         public.order_revisions%ROWTYPE;
BEGIN
  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('allowed', FALSE, 'reason', 'order_not_found');
  END IF;
  IF v_ord.status <> 'pending_payment'::public.order_status THEN
    RETURN jsonb_build_object('allowed', FALSE, 'reason', 'order_not_pending_payment', 'status', v_ord.status);
  END IF;

  SELECT COUNT(*) INTO v_pending_cnt
    FROM public.order_fulfilment_groups
   WHERE order_id = p_order_id
     AND acceptance_status = 'pending'::public.acceptance_status;
  IF v_pending_cnt > 0 THEN
    RETURN jsonb_build_object('allowed', FALSE, 'reason', 'awaiting_seller_decisions', 'pending_groups', v_pending_cnt);
  END IF;

  SELECT COALESCE(SUM(COALESCE(rejected_quantity, 0)), 0) INTO v_rej_cnt
    FROM public.order_items
   WHERE order_id = p_order_id;

  IF v_rej_cnt = 0 THEN
    RETURN jsonb_build_object(
      'allowed', TRUE,
      'reason', 'all_items_accepted',
      'payable_amount_inr', v_ord.grand_total_inr,
      'revision_id', NULL
    );
  END IF;

  SELECT * INTO v_rev
    FROM public.order_revisions
   WHERE order_id = p_order_id
   ORDER BY revision_number DESC
   LIMIT 1;

  IF NOT FOUND OR v_rev.status <> 'accepted' THEN
    RETURN jsonb_build_object(
      'allowed', FALSE,
      'reason', 'customer_revision_confirmation_required',
      'revision_id', v_rev.id,
      'revision_status', v_rev.status
    );
  END IF;

  RETURN jsonb_build_object(
    'allowed', TRUE,
    'reason', 'revised_order_confirmed',
    'payable_amount_inr', v_rev.revised_grand_total_inr,
    'revision_id', v_rev.id
  );
END;
$$;
REVOKE ALL ON FUNCTION public.is_order_payment_allowed(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.is_order_payment_allowed(UUID) TO authenticated, service_role;

DO $$
BEGIN
  IF to_regclass('public.order_revisions') IS NULL
     OR to_regprocedure('public.build_order_revision_if_ready(uuid)') IS NULL
     OR to_regprocedure('public.customer_respond_order_revision(uuid,text,text)') IS NULL
     OR to_regprocedure('public.is_order_payment_allowed(uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00031]: one or more order revision objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00031]: immutable order_revisions table, customer confirmation RPCs, and payment gate created.';
END;
$$;

COMMIT;

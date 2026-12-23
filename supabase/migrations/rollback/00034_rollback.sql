-- =============================================================================
-- PLAZ Rollback 00034: Payment Integrity Foundation (Batch F1)
-- Restores 00020 process_payment_capture() and removes 00034 tables/columns/indexes.
-- Preserves existing orders, payments, refunds, and financial_ledger_entries rows.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.initiate_payment_attempt(UUID, TEXT, TEXT, TEXT, INTEGER);

DROP POLICY IF EXISTS recon_exceptions_finance_read ON public.reconciliation_exceptions;
DROP TABLE IF EXISTS public.reconciliation_exceptions;

DROP POLICY IF EXISTS gw_batches_finance_read ON public.gateway_settlement_batches;
DROP TABLE IF EXISTS public.gateway_settlement_batches;

DROP TABLE IF EXISTS public.payment_webhook_events;

DROP TRIGGER IF EXISTS trg_payments_validate_revision ON public.payments;
DROP FUNCTION IF EXISTS public.validate_payment_revision_binding();

DROP INDEX IF EXISTS public.uq_payments_one_active_per_order;
DROP INDEX IF EXISTS public.uq_payments_idempotency_key;

ALTER TABLE public.payments
  DROP COLUMN IF EXISTS net_settled_inr,
  DROP COLUMN IF EXISTS gateway_tax_inr,
  DROP COLUMN IF EXISTS gateway_fee_inr,
  DROP COLUMN IF EXISTS expires_at,
  DROP COLUMN IF EXISTS idempotency_key,
  DROP COLUMN IF EXISTS revision_id;

-- Restore 00020 ledger account scopes
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_account_scope;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_account_scope
  CHECK (account_scope IN ('gateway_clearing', 'platform_revenue', 'seller_payable', 'customer_refunds', 'logistics_payable', 'adjustment_reserve')) NOT VALID;

-- Restore 00020 process_payment_capture() without revision_id reference
CREATE OR REPLACE FUNCTION public.process_payment_capture(
  p_gateway_name TEXT,
  p_gateway_order_id TEXT,
  p_gateway_payment_id TEXT,
  p_amount_paise BIGINT,
  p_currency TEXT,
  p_gateway_status TEXT,
  p_gateway_response JSONB DEFAULT '{}'::jsonb,
  p_payment_method TEXT DEFAULT NULL,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pay public.payments%ROWTYPE;
  v_order public.orders%ROWTYPE;
  v_expected_paise BIGINT;
  v_journal_id UUID := gen_random_uuid();
  v_res RECORD;
  v_oversold BOOLEAN := FALSE;
  v_conf_result JSONB;
BEGIN
  IF p_gateway_status <> 'captured' THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'payment_not_captured');
  END IF;
  IF upper(COALESCE(p_currency, '')) <> 'INR' THEN
    RAISE EXCEPTION 'Currency mismatch: expected INR, got %.', p_currency;
  END IF;

  SELECT * INTO v_pay
    FROM public.payments
   WHERE gateway_name = p_gateway_name AND gateway_order_id = p_gateway_order_id
     FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'found', FALSE, 'reason', 'payment_not_found');
  END IF;

  IF v_pay.status IN ('captured', 'partially_refunded', 'refunded') THEN
    IF v_pay.gateway_payment_id IS NOT NULL AND v_pay.gateway_payment_id <> p_gateway_payment_id THEN
      RAISE EXCEPTION 'Payment already captured with a different gateway_payment_id.';
    END IF;
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id);
  END IF;

  v_expected_paise := round(v_pay.amount_inr * 100)::BIGINT;
  IF p_amount_paise <> v_expected_paise THEN
    RAISE EXCEPTION 'Amount mismatch: expected % paise, received % paise.', v_expected_paise, p_amount_paise;
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = v_pay.order_id FOR UPDATE;

  UPDATE public.payments
     SET status = 'captured',
         gateway_payment_id = p_gateway_payment_id,
         payment_method = COALESCE(p_payment_method, payment_method),
         gateway_response_json = COALESCE(p_gateway_response, '{}'::jsonb),
         captured_at = NOW()
   WHERE id = v_pay.id;

  FOR v_res IN
    SELECT id FROM public.offer_capacity_reservations
     WHERE order_id = v_pay.order_id AND status IN ('reserved', 'expired')
     ORDER BY offer_id, id
     FOR UPDATE
  LOOP
    v_conf_result := public.confirm_offer_reservation(v_res.id, v_pay.order_id);
    IF COALESCE((v_conf_result->>'exception_oversold')::BOOLEAN, FALSE) THEN
      v_oversold := TRUE;
    END IF;
  END LOOP;

  IF v_order.status = 'pending_payment' AND NOT v_oversold THEN
    UPDATE public.orders SET status = 'confirmed', placed_at = COALESCE(placed_at, NOW()) WHERE id = v_order.id;
    UPDATE public.order_items SET fulfilment_status = 'confirmed' WHERE order_id = v_order.id AND fulfilment_status = 'pending_payment';
  END IF;

  INSERT INTO public.financial_ledger_entries (
    journal_id, idempotency_key, entry_type, direction, account_scope,
    order_id, payment_id, amount_inr, currency, description, metadata_json
  ) VALUES
  (v_journal_id, 'pay_cap_dr:' || v_pay.id::TEXT, 'payment_capture', 'debit', 'gateway_clearing',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Gateway payment captured', jsonb_build_object('gateway_payment_id', p_gateway_payment_id)),
  (v_journal_id, 'pay_cap_cr:' || v_pay.id::TEXT, 'payment_capture', 'credit', 'seller_payable',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Order funds held payable pending fulfilment/settlement', jsonb_build_object('gateway_payment_id', p_gateway_payment_id));

  RETURN jsonb_build_object(
    'ok', TRUE, 'idempotent', FALSE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id,
    'journal_id', v_journal_id, 'exception_oversold', v_oversold
  );
END;
$$;
REVOKE ALL ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) TO service_role;

DO $$
BEGIN
  IF to_regclass('public.payment_webhook_events') IS NOT NULL
     OR to_regclass('public.gateway_settlement_batches') IS NOT NULL
     OR to_regclass('public.reconciliation_exceptions') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00034 rollback]: Batch F1 tables still exist.';
  END IF;
  RAISE NOTICE 'PASS [00034 rollback]: Batch F1 objects removed and 00020 process_payment_capture restored.';
END;
$$;

COMMIT;

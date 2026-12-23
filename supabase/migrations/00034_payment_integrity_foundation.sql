-- =============================================================================
-- PLAZ Migration 00034: Payment Integrity Foundation (Batch F1)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Adds:
--   1. public.payments columns: revision_id, idempotency_key, expires_at,
--      gateway_fee_inr, gateway_tax_inr, net_settled_inr
--   2. Partial unique index preventing concurrent active attempts per order
--   3. trg_payments_validate_revision enforcing accepted revision binding
--   4. public.payment_webhook_events inbox table (unique provider+account+event)
--   5. public.gateway_settlement_batches & public.reconciliation_exceptions
--   6. public.initiate_payment_attempt() (service_role only)
--   7. Hardened public.process_payment_capture() with late-capture routing
--
-- Preserves 00026 claim_and_record_refund() (already two-phase approved -> processing -> completed).
-- Zero live gateway calls, zero wallet activation, zero payouts.
-- =============================================================================

BEGIN;

-- 1. Payment integrity & fee/settlement snapshot columns
ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS revision_id UUID NULL REFERENCES public.order_revisions(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT NULL,
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS gateway_fee_inr NUMERIC(12, 2) NULL CHECK (gateway_fee_inr IS NULL OR gateway_fee_inr >= 0),
  ADD COLUMN IF NOT EXISTS gateway_tax_inr NUMERIC(12, 2) NULL CHECK (gateway_tax_inr IS NULL OR gateway_tax_inr >= 0),
  ADD COLUMN IF NOT EXISTS net_settled_inr NUMERIC(12, 2) NULL CHECK (net_settled_inr IS NULL OR net_settled_inr >= 0);

CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_idempotency_key
  ON public.payments (idempotency_key)
  WHERE idempotency_key IS NOT NULL;

-- Database-level guard: at most ONE active ('initiated' or 'authorized') payment attempt per order
CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_one_active_per_order
  ON public.payments (order_id)
  WHERE status IN ('initiated', 'authorized');

-- Validate revision binding strictly on INSERT / UPDATE
CREATE OR REPLACE FUNCTION public.validate_payment_revision_binding()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rev public.order_revisions%ROWTYPE;
  v_latest_accepted UUID;
BEGIN
  IF TG_OP = 'INSERT' OR NEW.revision_id IS DISTINCT FROM OLD.revision_id THEN
    IF NEW.revision_id IS NOT NULL THEN
      SELECT * INTO v_rev FROM public.order_revisions WHERE id = NEW.revision_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Referenced order revision not found.' USING ERRCODE = 'P0002';
      END IF;
      IF v_rev.order_id <> NEW.order_id THEN
        RAISE EXCEPTION 'Payment revision_id belongs to a different order.' USING ERRCODE = '22023';
      END IF;
      IF v_rev.status <> 'accepted' THEN
        RAISE EXCEPTION 'Only accepted order revisions may be paid (current status: %).', v_rev.status USING ERRCODE = '22023';
      END IF;
      SELECT id INTO v_latest_accepted
        FROM public.order_revisions
       WHERE order_id = NEW.order_id AND status = 'accepted'
       ORDER BY revision_number DESC
       LIMIT 1;
      IF v_latest_accepted IS NOT NULL AND v_latest_accepted <> NEW.revision_id THEN
        RAISE EXCEPTION 'Cannot bind payment to a superseded order revision.' USING ERRCODE = '22023';
      END IF;
    ELSIF TG_OP = 'INSERT' AND NEW.status = 'initiated' THEN
      SELECT id INTO v_latest_accepted
        FROM public.order_revisions
       WHERE order_id = NEW.order_id AND status = 'accepted'
       ORDER BY revision_number DESC
       LIMIT 1;
      IF v_latest_accepted IS NOT NULL THEN
        RAISE EXCEPTION 'Order has an accepted revision; payment must bind revision_id %.', v_latest_accepted USING ERRCODE = '22023';
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payments_validate_revision ON public.payments;
CREATE TRIGGER trg_payments_validate_revision
  BEFORE INSERT OR UPDATE ON public.payments
  FOR EACH ROW EXECUTE FUNCTION public.validate_payment_revision_binding();

-- Extend ledger account scopes to include suspense_late_capture (never inflates seller_payable)
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_account_scope;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_account_scope
  CHECK (account_scope IN (
    'gateway_clearing', 'platform_revenue', 'seller_payable',
    'customer_refunds', 'logistics_payable', 'adjustment_reserve',
    'suspense_late_capture'
  )) NOT VALID;

-- 2. Webhook event inbox (replay protection & independent recoverability)
CREATE TABLE IF NOT EXISTS public.payment_webhook_events (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  gateway_name       TEXT NOT NULL,
  gateway_account_id TEXT NOT NULL DEFAULT 'default',
  gateway_event_id   TEXT NOT NULL,
  event_type         TEXT NOT NULL,
  signature_valid    BOOLEAN NOT NULL,
  payment_reference  TEXT NULL,
  order_id           UUID NULL REFERENCES public.orders(id) ON DELETE SET NULL,
  payment_id         UUID NULL REFERENCES public.payments(id) ON DELETE SET NULL,
  payload_sanitized  JSONB NOT NULL DEFAULT '{}'::jsonb,
  processing_status  TEXT NOT NULL DEFAULT 'received'
                     CHECK (processing_status IN ('received', 'processing', 'processed', 'ignored', 'failed', 'rejected_signature')),
  error_message      TEXT NULL,
  received_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  processed_at       TIMESTAMPTZ NULL,
  UNIQUE (gateway_name, gateway_account_id, gateway_event_id)
);

ALTER TABLE public.payment_webhook_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.payment_webhook_events FROM PUBLIC, anon, authenticated;
GRANT ALL ON TABLE public.payment_webhook_events TO service_role;

-- 3. Reconciliation foundation tables
CREATE TABLE IF NOT EXISTS public.gateway_settlement_batches (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  gateway_name       TEXT NOT NULL,
  batch_reference    TEXT NOT NULL UNIQUE,
  period_start       DATE NOT NULL,
  period_end         DATE NOT NULL CHECK (period_end >= period_start),
  gross_captured_inr NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (gross_captured_inr >= 0),
  gateway_fee_inr    NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (gateway_fee_inr >= 0),
  gateway_tax_inr    NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (gateway_tax_inr >= 0),
  refunds_inr        NUMERIC(14, 2) NOT NULL DEFAULT 0 CHECK (refunds_inr >= 0),
  net_settled_inr    NUMERIC(14, 2) NOT NULL DEFAULT 0,
  status             TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'matched', 'discrepancy', 'closed')),
  metadata_json      JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.gateway_settlement_batches ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.gateway_settlement_batches FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.gateway_settlement_batches TO authenticated;
GRANT ALL ON TABLE public.gateway_settlement_batches TO service_role;

DROP POLICY IF EXISTS gw_batches_finance_read ON public.gateway_settlement_batches;
CREATE POLICY gw_batches_finance_read ON public.gateway_settlement_batches
  FOR SELECT TO authenticated
  USING (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role));

CREATE TABLE IF NOT EXISTS public.reconciliation_exceptions (
  id                  UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  batch_id            UUID NULL REFERENCES public.gateway_settlement_batches(id) ON DELETE SET NULL,
  exception_type      TEXT NOT NULL CHECK (exception_type IN (
                        'unmatched_gateway_tx', 'amount_mismatch', 'duplicate_capture',
                        'late_capture', 'refund_discrepancy'
                      )),
  severity            TEXT NOT NULL DEFAULT 'high' CHECK (severity IN ('medium', 'high', 'critical')),
  order_id            UUID NULL REFERENCES public.orders(id) ON DELETE SET NULL,
  payment_id          UUID NULL REFERENCES public.payments(id) ON DELETE SET NULL,
  refund_id           UUID NULL REFERENCES public.refunds(id) ON DELETE SET NULL,
  gateway_payment_id  TEXT NULL,
  expected_amount_inr NUMERIC(14, 2) NULL,
  observed_amount_inr NUMERIC(14, 2) NULL,
  description         TEXT NOT NULL,
  status              TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'investigating', 'resolved', 'waived')),
  resolution_notes    TEXT NULL,
  resolved_by         UUID NULL REFERENCES public.users(id) ON DELETE SET NULL,
  resolved_at         TIMESTAMPTZ NULL,
  created_at          TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.reconciliation_exceptions ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.reconciliation_exceptions FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.reconciliation_exceptions TO authenticated;
GRANT ALL ON TABLE public.reconciliation_exceptions TO service_role;

DROP POLICY IF EXISTS recon_exceptions_finance_read ON public.reconciliation_exceptions;
CREATE POLICY recon_exceptions_finance_read ON public.reconciliation_exceptions
  FOR SELECT TO authenticated
  USING (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role));

-- 4. Atomic payment attempt initiation RPC (idempotent + stale cleanup + order lock)
CREATE OR REPLACE FUNCTION public.initiate_payment_attempt(
  p_order_id        UUID,
  p_idempotency_key TEXT,
  p_payment_method  TEXT DEFAULT 'upi',
  p_gateway_name    TEXT DEFAULT 'pending_selection',
  p_ttl_minutes     INTEGER DEFAULT 30
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_key       TEXT := NULLIF(btrim(COALESCE(p_idempotency_key, '')), '');
  v_ord       public.orders%ROWTYPE;
  v_existing  public.payments%ROWTYPE;
  v_gate      JSONB;
  v_rev_id    UUID;
  v_payable   NUMERIC(12, 2);
  v_pay       public.payments%ROWTYPE;
BEGIN
  IF v_key IS NULL OR length(v_key) < 8 THEN
    RAISE EXCEPTION 'idempotency_key (min 8 chars) is required.' USING ERRCODE = '22023';
  END IF;
  IF p_payment_method = 'wallet' THEN
    RAISE EXCEPTION 'Stored-value customer wallet is disabled pending regulatory review.' USING ERRCODE = '42501';
  END IF;

  -- Lock order row to serialize concurrent attempts across different idempotency keys
  SELECT * INTO v_ord FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Order not found.' USING ERRCODE = 'P0002';
  END IF;

  -- Idempotency key replay check
  SELECT * INTO v_existing FROM public.payments WHERE idempotency_key = v_key;
  IF FOUND THEN
    IF v_existing.order_id <> p_order_id THEN
      RAISE EXCEPTION 'idempotency_key already used for a different order.' USING ERRCODE = '22023';
    END IF;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'payment_id', v_existing.id,
      'order_id', v_existing.order_id,
      'revision_id', v_existing.revision_id,
      'amount_inr', v_existing.amount_inr,
      'status', v_existing.status
    );
  END IF;

  -- Authoritative Batch D2 payment gate check
  v_gate := public.is_order_payment_allowed(p_order_id);
  IF NOT COALESCE((v_gate->>'allowed')::BOOLEAN, FALSE) THEN
    RAISE EXCEPTION 'Order not eligible for payment: %.', COALESCE(v_gate->>'reason', 'blocked') USING ERRCODE = '22023';
  END IF;

  v_payable := (v_gate->>'payable_amount_inr')::NUMERIC(12, 2);
  SELECT id INTO v_rev_id
    FROM public.order_revisions
   WHERE order_id = p_order_id AND status = 'accepted'
   ORDER BY revision_number DESC
   LIMIT 1;

  -- Expire stale initiated attempts so safe retry can proceed
  UPDATE public.payments
     SET status = 'failed'::public.payment_status,
         failed_at = NOW()
   WHERE order_id = p_order_id
     AND status = 'initiated'::public.payment_status
     AND expires_at IS NOT NULL
     AND expires_at < NOW();

  -- Block concurrent active attempt with a different idempotency key
  IF EXISTS (
    SELECT 1 FROM public.payments
     WHERE order_id = p_order_id AND status IN ('initiated', 'authorized')
  ) THEN
    RAISE EXCEPTION 'An active payment attempt already exists for this order.' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.payments (
    order_id, customer_id, revision_id, idempotency_key,
    gateway_name, payment_method, amount_inr, currency, status, expires_at
  ) VALUES (
    p_order_id, v_ord.customer_id, v_rev_id, v_key,
    p_gateway_name, p_payment_method, v_payable, 'INR', 'initiated',
    NOW() + make_interval(mins => GREATEST(5, COALESCE(p_ttl_minutes, 30)))
  ) RETURNING * INTO v_pay;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'payment_id', v_pay.id,
    'order_id', v_pay.order_id,
    'revision_id', v_pay.revision_id,
    'amount_inr', v_pay.amount_inr,
    'status', v_pay.status,
    'expires_at', v_pay.expires_at
  );
END;
$$;
REVOKE ALL ON FUNCTION public.initiate_payment_attempt(UUID, TEXT, TEXT, TEXT, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.initiate_payment_attempt(UUID, TEXT, TEXT, TEXT, INTEGER) TO service_role;

-- 5. Hardened process_payment_capture() with revision check & late-capture exception routing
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
  v_late_capture BOOLEAN := FALSE;
  v_latest_rev UUID;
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

  -- Idempotent replay check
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

  -- Detect late capture (order already cancelled/refunded OR revision superseded)
  SELECT id INTO v_latest_rev
    FROM public.order_revisions
   WHERE order_id = v_order.id AND status = 'accepted'
   ORDER BY revision_number DESC
   LIMIT 1;

  IF v_order.status <> 'pending_payment'
     OR (v_latest_rev IS NOT NULL AND v_pay.revision_id IS DISTINCT FROM v_latest_rev) THEN
    v_late_capture := TRUE;
  END IF;

  UPDATE public.payments
     SET status = 'captured',
         gateway_payment_id = p_gateway_payment_id,
         payment_method = COALESCE(p_payment_method, payment_method),
         gateway_response_json = COALESCE(p_gateway_response, '{}'::jsonb),
         captured_at = NOW()
   WHERE id = v_pay.id;

  IF v_late_capture THEN
    -- Record captured funds in suspense (never inflate seller payable or confirm cancelled order)
    INSERT INTO public.financial_ledger_entries (
      journal_id, idempotency_key, entry_type, direction, account_scope,
      order_id, payment_id, amount_inr, currency, description, metadata_json
    ) VALUES
    (v_journal_id, 'pay_cap_dr:' || v_pay.id::TEXT, 'payment_capture', 'debit', 'gateway_clearing',
     v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Late gateway payment captured',
     jsonb_build_object('gateway_payment_id', p_gateway_payment_id, 'late_capture', TRUE)),
    (v_journal_id, 'pay_cap_cr:' || v_pay.id::TEXT, 'payment_capture', 'credit', 'suspense_late_capture',
     v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Held for controlled refund/recovery',
     jsonb_build_object('gateway_payment_id', p_gateway_payment_id, 'late_capture', TRUE));

    INSERT INTO public.reconciliation_exceptions (
      exception_type, severity, order_id, payment_id, gateway_payment_id,
      expected_amount_inr, observed_amount_inr, description
    ) VALUES (
      'late_capture', 'critical', v_order.id, v_pay.id, p_gateway_payment_id,
      v_pay.amount_inr, (p_amount_paise::NUMERIC / 100.0),
      format('Genuine capture received for order in status %s (revision mismatch: %s). Controlled refund required.',
             v_order.status, (v_latest_rev IS NOT NULL AND v_pay.revision_id IS DISTINCT FROM v_latest_rev))
    );

    INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
    VALUES (
      p_actor_user_id, 'PAYMENT_CAPTURED_LATE_EXCEPTION', 'payments', v_pay.id::TEXT,
      jsonb_build_object('order_id', v_pay.order_id, 'order_status', v_order.status, 'amount_inr', v_pay.amount_inr, 'journal_id', v_journal_id)
    );

    RETURN jsonb_build_object(
      'ok', TRUE, 'idempotent', FALSE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id,
      'journal_id', v_journal_id, 'late_capture', TRUE, 'exception_oversold', FALSE
    );
  END IF;

  -- Confirm every offer capacity reservation bound to this order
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

  -- Balanced double-entry journal (DR gateway_clearing / CR seller_payable)
  INSERT INTO public.financial_ledger_entries (
    journal_id, idempotency_key, entry_type, direction, account_scope,
    order_id, payment_id, amount_inr, currency, description, metadata_json
  ) VALUES
  (v_journal_id, 'pay_cap_dr:' || v_pay.id::TEXT, 'payment_capture', 'debit', 'gateway_clearing',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Gateway payment captured', jsonb_build_object('gateway_payment_id', p_gateway_payment_id)),
  (v_journal_id, 'pay_cap_cr:' || v_pay.id::TEXT, 'payment_capture', 'credit', 'seller_payable',
   v_pay.order_id, v_pay.id, v_pay.amount_inr, 'INR', 'Order funds held payable pending fulfilment/settlement', jsonb_build_object('gateway_payment_id', p_gateway_payment_id));

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (p_actor_user_id, 'PAYMENT_CAPTURED', 'payments', v_pay.id::TEXT,
    jsonb_build_object('order_id', v_pay.order_id, 'amount_inr', v_pay.amount_inr, 'journal_id', v_journal_id, 'oversold_exception', v_oversold));

  RETURN jsonb_build_object(
    'ok', TRUE, 'idempotent', FALSE, 'payment_id', v_pay.id, 'order_id', v_pay.order_id,
    'journal_id', v_journal_id, 'late_capture', FALSE, 'exception_oversold', v_oversold
  );
END;
$$;
REVOKE ALL ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) TO service_role;

DO $$
BEGIN
  IF to_regclass('public.payment_webhook_events') IS NULL
     OR to_regclass('public.gateway_settlement_batches') IS NULL
     OR to_regclass('public.reconciliation_exceptions') IS NULL
     OR to_regprocedure('public.initiate_payment_attempt(uuid,text,text,text,integer)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00034]: one or more Batch F1 objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00034]: payment integrity, revision binding, webhook inbox, and reconciliation foundation created.';
END;
$$;

COMMIT;

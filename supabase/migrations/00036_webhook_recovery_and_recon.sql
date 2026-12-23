-- =============================================================================
-- PLAZ Migration 00036: Automated Webhook Recovery & Reconciliation (Batch F4)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Extends public.payment_webhook_events with retry, lease_token, backoff,
-- dead-letter columns, and ops/finance SELECT RLS policy.
-- Adds 4 SECURITY DEFINER RPCs (search_path = public, pg_temp):
--   1. public.claim_retryable_webhook_events(p_limit, p_lease_seconds)
--   2. public.complete_webhook_event_attempt(p_event_id, p_lease_token, p_outcome, p_error_message)
--   3. public.reconcile_gateway_batch(p_gateway_name, p_batch_reference, p_period_start, p_period_end, p_provider_records)
--   4. public.admin_requeue_webhook_event(p_event_id, p_reason)
--
-- Zero changes to migrations 00028–00035. Zero financial ledger mutations.
-- =============================================================================

BEGIN;

-- 1. Extend payment_webhook_events with lease & retry metadata
ALTER TABLE public.payment_webhook_events
  ADD COLUMN IF NOT EXISTS attempt_count    INTEGER NOT NULL DEFAULT 0 CHECK (attempt_count >= 0),
  ADD COLUMN IF NOT EXISTS max_attempts     INTEGER NOT NULL DEFAULT 5 CHECK (max_attempts > 0),
  ADD COLUMN IF NOT EXISTS next_retry_at    TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS last_attempt_at  TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS locked_until     TIMESTAMPTZ NULL,
  ADD COLUMN IF NOT EXISTS lease_token      UUID NULL,
  ADD COLUMN IF NOT EXISTS dead_lettered_at TIMESTAMPTZ NULL;

-- Expand processing_status CHECK to allow 'dead_letter'
ALTER TABLE public.payment_webhook_events DROP CONSTRAINT IF EXISTS payment_webhook_events_processing_status_check;
ALTER TABLE public.payment_webhook_events ADD CONSTRAINT payment_webhook_events_processing_status_check
  CHECK (processing_status IN ('received', 'processing', 'processed', 'ignored', 'failed', 'dead_letter', 'rejected_signature'));

CREATE INDEX IF NOT EXISTS idx_webhook_events_retry_queue
  ON public.payment_webhook_events (processing_status, next_retry_at, locked_until)
  WHERE processing_status IN ('received', 'failed', 'processing');

-- Allow ops_admin & finance_manager read-only visibility (writes stay service_role only)
GRANT SELECT ON TABLE public.payment_webhook_events TO authenticated;
DROP POLICY IF EXISTS webhook_events_finance_read ON public.payment_webhook_events;
CREATE POLICY webhook_events_finance_read ON public.payment_webhook_events
  FOR SELECT TO authenticated
  USING (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role));

-- 2. Claim retryable signature-verified webhook events with lease_token (service_role only)
CREATE OR REPLACE FUNCTION public.claim_retryable_webhook_events(
  p_limit         INTEGER DEFAULT 20,
  p_lease_seconds INTEGER DEFAULT 120
)
RETURNS TABLE (
  event_id           UUID,
  lease_token        UUID,
  gateway_name       TEXT,
  gateway_account_id TEXT,
  gateway_event_id   TEXT,
  event_type         TEXT,
  payment_reference  TEXT,
  payload_sanitized  JSONB,
  attempt_count      INTEGER,
  max_attempts       INTEGER
)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_now   TIMESTAMPTZ := NOW();
  v_lease TIMESTAMPTZ := v_now + make_interval(secs => GREATEST(15, COALESCE(p_lease_seconds, 120)));
  v_rec   RECORD;
  v_tok   UUID;
BEGIN
  FOR v_rec IN
    SELECT e.id
      FROM public.payment_webhook_events e
     WHERE e.signature_valid = TRUE
       AND e.attempt_count < e.max_attempts
       AND (
         e.processing_status = 'received'
         OR (e.processing_status = 'failed' AND (e.next_retry_at IS NULL OR e.next_retry_at <= v_now))
         OR (e.processing_status = 'processing' AND (e.locked_until IS NULL OR e.locked_until <= v_now))
       )
     ORDER BY e.received_at ASC
     LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 20), 100))
     FOR UPDATE OF e SKIP LOCKED
  LOOP
    v_tok := gen_random_uuid();
    UPDATE public.payment_webhook_events e
       SET processing_status = 'processing',
           lease_token       = v_tok,
           locked_until      = v_lease,
           attempt_count     = e.attempt_count + 1,
           last_attempt_at   = v_now
     WHERE e.id = v_rec.id
     RETURNING
       e.id, e.lease_token, e.gateway_name, e.gateway_account_id,
       e.gateway_event_id, e.event_type, e.payment_reference,
       e.payload_sanitized, e.attempt_count, e.max_attempts
     INTO
       event_id, lease_token, gateway_name, gateway_account_id,
       gateway_event_id, event_type, payment_reference,
       payload_sanitized, attempt_count, max_attempts;
    RETURN NEXT;
  END LOOP;
END;
$$;
REVOKE ALL ON FUNCTION public.claim_retryable_webhook_events(INTEGER, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_retryable_webhook_events(INTEGER, INTEGER) TO service_role;

-- 3. Complete claimed webhook attempt (strictly bound to active lease_token)
CREATE OR REPLACE FUNCTION public.complete_webhook_event_attempt(
  p_event_id      UUID,
  p_lease_token   UUID,
  p_outcome       TEXT,
  p_error_message TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ev   public.payment_webhook_events%ROWTYPE;
  v_now  TIMESTAMPTZ := NOW();
  v_next TEXT;
  v_wait INTERVAL;
BEGIN
  IF p_outcome NOT IN ('processed', 'ignored', 'failed') THEN
    RAISE EXCEPTION 'Invalid outcome: %.', p_outcome USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ev FROM public.payment_webhook_events WHERE id = p_event_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'event_not_found');
  END IF;

  -- Never overwrite an already finalized event or accept a stale/wrong lease_token
  IF v_ev.processing_status IN ('processed', 'ignored') THEN
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'status', v_ev.processing_status);
  END IF;
  IF v_ev.processing_status <> 'processing' OR v_ev.lease_token IS DISTINCT FROM p_lease_token THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'stale_or_invalid_lease');
  END IF;

  IF p_outcome = 'failed' THEN
    IF v_ev.attempt_count >= v_ev.max_attempts THEN
      v_next := 'dead_letter';
    ELSE
      v_next := 'failed';
      v_wait := CASE v_ev.attempt_count
                  WHEN 1 THEN interval '1 minute'
                  WHEN 2 THEN interval '5 minutes'
                  WHEN 3 THEN interval '15 minutes'
                  ELSE interval '60 minutes'
                END;
    END IF;
  ELSE
    v_next := p_outcome;
  END IF;

  UPDATE public.payment_webhook_events
     SET processing_status = v_next,
         error_message     = NULLIF(btrim(COALESCE(p_error_message, '')), ''),
         lease_token       = NULL,
         locked_until      = NULL,
         next_retry_at     = CASE WHEN v_next = 'failed' THEN v_now + v_wait ELSE NULL END,
         processed_at      = CASE WHEN v_next IN ('processed', 'ignored') THEN v_now ELSE processed_at END,
         dead_lettered_at  = CASE WHEN v_next = 'dead_letter' THEN v_now ELSE dead_lettered_at END
   WHERE id = p_event_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'event_id', p_event_id,
    'status', v_next,
    'attempt_count', v_ev.attempt_count,
    'next_retry_at', CASE WHEN v_next = 'failed' THEN v_now + v_wait ELSE NULL END
  );
END;
$$;
REVOKE ALL ON FUNCTION public.complete_webhook_event_attempt(UUID, UUID, TEXT, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.complete_webhook_event_attempt(UUID, UUID, TEXT, TEXT) TO service_role;

-- 4. Provider-agnostic reconciliation batch RPC (idempotent, zero ledger edits)
CREATE OR REPLACE FUNCTION public.reconcile_gateway_batch(
  p_gateway_name     TEXT,
  p_batch_reference  TEXT,
  p_period_start     DATE,
  p_period_end       DATE,
  p_provider_records JSONB DEFAULT '[]'::jsonb
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_batch_id    UUID;
  v_existing    public.gateway_settlement_batches%ROWTYPE;
  v_rec         JSONB;
  v_gw_pay_id   TEXT;
  v_gw_ord_id   TEXT;
  v_amount_paise BIGINT;
  v_currency    TEXT;
  v_gw_status   TEXT;
  v_pay         public.payments%ROWTYPE;
  v_matched     INT := 0;
  v_exceptions  INT := 0;
  v_gross_inr   NUMERIC(14, 2) := 0;
BEGIN
  IF p_period_end < p_period_start THEN
    RAISE EXCEPTION 'period_end must be on or after period_start.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_existing
    FROM public.gateway_settlement_batches
   WHERE batch_reference = p_batch_reference;
  IF FOUND THEN
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'batch_id', v_existing.id,
      'batch_reference', v_existing.batch_reference,
      'status', v_existing.status
    );
  END IF;

  INSERT INTO public.gateway_settlement_batches (
    gateway_name, batch_reference, period_start, period_end, status
  ) VALUES (
    p_gateway_name, p_batch_reference, p_period_start, p_period_end, 'pending'
  ) RETURNING id INTO v_batch_id;

  FOR v_rec IN SELECT * FROM jsonb_array_elements(COALESCE(p_provider_records, '[]'::jsonb))
  LOOP
    v_gw_pay_id    := NULLIF(btrim(COALESCE(v_rec->>'gateway_payment_id', '')), '');
    v_gw_ord_id    := NULLIF(btrim(COALESCE(v_rec->>'gateway_order_id', '')), '');
    v_amount_paise := COALESCE((v_rec->>'amount_paise')::BIGINT, 0);
    v_currency     := upper(COALESCE(v_rec->>'currency', 'INR'));
    v_gw_status    := lower(COALESCE(v_rec->>'status', 'captured'));

    IF v_gw_status = 'captured' THEN
      v_gross_inr := v_gross_inr + (v_amount_paise::NUMERIC / 100.0);
    END IF;

    SELECT * INTO v_pay
      FROM public.payments
     WHERE gateway_name = p_gateway_name
       AND (
         (v_gw_pay_id IS NOT NULL AND gateway_payment_id = v_gw_pay_id)
         OR (v_gw_ord_id IS NOT NULL AND gateway_order_id = v_gw_ord_id)
       )
     ORDER BY created_at DESC
     LIMIT 1;

    IF NOT FOUND THEN
      INSERT INTO public.reconciliation_exceptions (
        batch_id, exception_type, severity, gateway_payment_id,
        observed_amount_inr, description
      ) VALUES (
        v_batch_id, 'unmatched_gateway_tx', 'high', v_gw_pay_id,
        (v_amount_paise::NUMERIC / 100.0),
        format('Gateway transaction %s (order %s) missing in PLAZ payments.', COALESCE(v_gw_pay_id, 'n/a'), COALESCE(v_gw_ord_id, 'n/a'))
      );
      v_exceptions := v_exceptions + 1;
    ELSIF v_currency <> 'INR' OR round(v_pay.amount_inr * 100)::BIGINT <> v_amount_paise THEN
      INSERT INTO public.reconciliation_exceptions (
        batch_id, exception_type, severity, order_id, payment_id, gateway_payment_id,
        expected_amount_inr, observed_amount_inr, description
      ) VALUES (
        v_batch_id, 'amount_mismatch', 'critical', v_pay.order_id, v_pay.id, v_gw_pay_id,
        v_pay.amount_inr, (v_amount_paise::NUMERIC / 100.0),
        format('Amount/currency mismatch for %s: expected %s INR, observed %s %s.',
               COALESCE(v_gw_pay_id, v_pay.id::TEXT), v_pay.amount_inr, (v_amount_paise::NUMERIC / 100.0), v_currency)
      );
      v_exceptions := v_exceptions + 1;
    ELSIF v_pay.gateway_payment_id IS NOT NULL AND v_gw_pay_id IS NOT NULL AND v_pay.gateway_payment_id <> v_gw_pay_id THEN
      INSERT INTO public.reconciliation_exceptions (
        batch_id, exception_type, severity, order_id, payment_id, gateway_payment_id,
        expected_amount_inr, observed_amount_inr, description
      ) VALUES (
        v_batch_id, 'duplicate_capture', 'critical', v_pay.order_id, v_pay.id, v_gw_pay_id,
        v_pay.amount_inr, (v_amount_paise::NUMERIC / 100.0),
        format('Conflicting gateway payment IDs: PLAZ=%s, Provider=%s.', v_pay.gateway_payment_id, v_gw_pay_id)
      );
      v_exceptions := v_exceptions + 1;
    ELSE
      v_matched := v_matched + 1;
    END IF;
  END LOOP;

  UPDATE public.gateway_settlement_batches
     SET gross_captured_inr = v_gross_inr,
         net_settled_inr    = v_gross_inr,
         status             = CASE WHEN v_exceptions = 0 THEN 'matched' ELSE 'discrepancy' END,
         metadata_json      = jsonb_build_object('matched_count', v_matched, 'exception_count', v_exceptions),
         updated_at         = NOW()
   WHERE id = v_batch_id;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'batch_id', v_batch_id,
    'batch_reference', p_batch_reference,
    'matched_count', v_matched,
    'exception_count', v_exceptions,
    'status', CASE WHEN v_exceptions = 0 THEN 'matched' ELSE 'discrepancy' END
  );
END;
$$;
REVOKE ALL ON FUNCTION public.reconcile_gateway_batch(TEXT, TEXT, DATE, DATE, JSONB) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_gateway_batch(TEXT, TEXT, DATE, DATE, JSONB) TO service_role;

-- 5. Audited Admin/Finance manual requeue for failed or dead_letter webhook events
CREATE OR REPLACE FUNCTION public.admin_requeue_webhook_event(
  p_event_id UUID,
  p_reason   TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor  UUID := (SELECT auth.uid());
  v_reason TEXT := btrim(COALESCE(p_reason, ''));
  v_ev     public.payment_webhook_events%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role)) THEN
    RAISE EXCEPTION 'Only authorised ops admins or finance managers may requeue webhook events.'
      USING ERRCODE = '42501';
  END IF;
  IF length(v_reason) < 10 THEN
    RAISE EXCEPTION 'Reason (min 10 characters) is mandatory to requeue a webhook event.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_ev FROM public.payment_webhook_events WHERE id = p_event_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Webhook event not found.' USING ERRCODE = 'P0002';
  END IF;
  IF NOT v_ev.signature_valid THEN
    RAISE EXCEPTION 'Cannot requeue a webhook event with an invalid signature.' USING ERRCODE = '22023';
  END IF;
  IF v_ev.processing_status NOT IN ('failed', 'dead_letter') THEN
    RAISE EXCEPTION 'Only failed or dead_letter events may be requeued (current: %).', v_ev.processing_status
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.payment_webhook_events
     SET processing_status = 'received',
         attempt_count     = 0,
         next_retry_at     = NOW(),
         locked_until      = NULL,
         lease_token       = NULL,
         dead_lettered_at  = NULL,
         error_message     = NULL
   WHERE id = p_event_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor, 'WEBHOOK_EVENT_REQUEUED', 'payment_webhook_events', p_event_id::TEXT,
    jsonb_build_object('processing_status', v_ev.processing_status, 'attempt_count', v_ev.attempt_count),
    jsonb_build_object('processing_status', 'received', 'reason', v_reason)
  );

  RETURN jsonb_build_object('ok', TRUE, 'event_id', p_event_id, 'status', 'received');
END;
$$;
REVOKE ALL ON FUNCTION public.admin_requeue_webhook_event(UUID, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_requeue_webhook_event(UUID, TEXT) TO authenticated;

DO $$
BEGIN
  IF to_regprocedure('public.claim_retryable_webhook_events(integer,integer)') IS NULL
     OR to_regprocedure('public.complete_webhook_event_attempt(uuid,uuid,text,text)') IS NULL
     OR to_regprocedure('public.reconcile_gateway_batch(text,text,date,date,jsonb)') IS NULL
     OR to_regprocedure('public.admin_requeue_webhook_event(uuid,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00036]: one or more Batch F4 RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00036]: webhook recovery lease RPCs, reconciliation engine, and requeue RPC created.';
END;
$$;

COMMIT;

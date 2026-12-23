-- =============================================================================
-- PLAZ Migration 00037: Refund & Settlement Financial Controls (Batch F5)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Adds 3 SECURITY DEFINER RPCs (search_path = public, pg_temp):
--   1. public.reconcile_refund_batch(p_gateway_name, p_batch_reference, p_provider_refunds, p_processing_sla_hours)
--   2. public.verify_gateway_gross_to_net(p_batch_id, p_adjustments_inr)
--   3. public.verify_seller_settlement_integrity(p_settlement_id)
--
-- Zero changes to migrations 00028–00036.
-- Zero direct financial ledger edits, zero live refund/payout/wallet execution.
-- =============================================================================

BEGIN;

-- 1. Refund reconciliation RPC (service_role only; deterministic & idempotent)
CREATE OR REPLACE FUNCTION public.reconcile_refund_batch(
  p_gateway_name         TEXT,
  p_batch_reference      TEXT,
  p_provider_refunds     JSONB DEFAULT '[]'::jsonb,
  p_processing_sla_hours INTEGER DEFAULT 48
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_rec           JSONB;
  v_gw_ref_id     TEXT;
  v_gw_pay_id     TEXT;
  v_currency      TEXT;
  v_amount_paise  BIGINT;
  v_ref           public.refunds%ROWTYPE;
  v_stuck         RECORD;
  v_matched       INT := 0;
  v_exceptions    INT := 0;
  v_sla_hours     INT := GREATEST(1, COALESCE(p_processing_sla_hours, 48));
  v_seen_gw_ids   TEXT[] := ARRAY[]::TEXT[];
  v_desc          TEXT;
BEGIN
  -- Pass 1: Compare provider refunds against PLAZ refunds
  FOR v_rec IN SELECT * FROM jsonb_array_elements(COALESCE(p_provider_refunds, '[]'::jsonb))
  LOOP
    v_gw_ref_id    := NULLIF(btrim(COALESCE(v_rec->>'gateway_refund_id', '')), '');
    v_gw_pay_id    := NULLIF(btrim(COALESCE(v_rec->>'gateway_payment_id', '')), '');
    v_currency     := upper(COALESCE(v_rec->>'currency', 'INR'));
    v_amount_paise := COALESCE((v_rec->>'amount_paise')::BIGINT, 0);

    IF v_gw_ref_id IS NOT NULL AND v_gw_ref_id = ANY(v_seen_gw_ids) THEN
      v_desc := format('[%s] Duplicate provider refund reference %s within batch.', p_batch_reference, v_gw_ref_id);
      IF NOT EXISTS (SELECT 1 FROM public.reconciliation_exceptions WHERE exception_type = 'refund_discrepancy' AND description = v_desc) THEN
        INSERT INTO public.reconciliation_exceptions (exception_type, severity, gateway_payment_id, observed_amount_inr, description)
        VALUES ('refund_discrepancy', 'critical', v_gw_pay_id, (v_amount_paise::NUMERIC / 100.0), v_desc);
      END IF;
      v_exceptions := v_exceptions + 1;
      CONTINUE;
    END IF;

    IF v_gw_ref_id IS NOT NULL THEN
      v_seen_gw_ids := array_append(v_seen_gw_ids, v_gw_ref_id);
    END IF;

    SELECT r.* INTO v_ref
      FROM public.refunds r
      LEFT JOIN public.payments p ON p.id = r.payment_id
     WHERE (v_gw_ref_id IS NOT NULL AND r.gateway_refund_id = v_gw_ref_id)
        OR (v_gw_pay_id IS NOT NULL AND p.gateway_payment_id = v_gw_pay_id AND p.gateway_name = p_gateway_name)
     ORDER BY r.created_at DESC
     LIMIT 1;

    IF NOT FOUND THEN
      v_desc := format('[%s] Provider refund %s (payment %s) missing in PLAZ refunds.', p_batch_reference, COALESCE(v_gw_ref_id, 'n/a'), COALESCE(v_gw_pay_id, 'n/a'));
      IF NOT EXISTS (SELECT 1 FROM public.reconciliation_exceptions WHERE exception_type = 'refund_discrepancy' AND description = v_desc) THEN
        INSERT INTO public.reconciliation_exceptions (exception_type, severity, gateway_payment_id, observed_amount_inr, description)
        VALUES ('refund_discrepancy', 'critical', v_gw_pay_id, (v_amount_paise::NUMERIC / 100.0), v_desc);
      END IF;
      v_exceptions := v_exceptions + 1;
    ELSIF v_currency <> 'INR' OR round(v_ref.amount_inr * 100)::BIGINT <> v_amount_paise THEN
      v_desc := format('[%s] Refund amount/currency mismatch for %s: PLAZ=%s INR, Provider=%s %s.', p_batch_reference, COALESCE(v_gw_ref_id, v_ref.id::TEXT), v_ref.amount_inr, (v_amount_paise::NUMERIC / 100.0), v_currency);
      IF NOT EXISTS (SELECT 1 FROM public.reconciliation_exceptions WHERE exception_type = 'refund_discrepancy' AND description = v_desc) THEN
        INSERT INTO public.reconciliation_exceptions (exception_type, severity, order_id, payment_id, refund_id, gateway_payment_id, expected_amount_inr, observed_amount_inr, description)
        VALUES ('refund_discrepancy', 'critical', v_ref.order_id, v_ref.payment_id, v_ref.id, v_gw_pay_id, v_ref.amount_inr, (v_amount_paise::NUMERIC / 100.0), v_desc);
      END IF;
      v_exceptions := v_exceptions + 1;
    ELSIF v_ref.gateway_refund_id IS NOT NULL AND v_gw_ref_id IS NOT NULL AND v_ref.gateway_refund_id <> v_gw_ref_id THEN
      v_desc := format('[%s] Conflicting gateway_refund_id for refund %s: PLAZ=%s, Provider=%s.', p_batch_reference, v_ref.id, v_ref.gateway_refund_id, v_gw_ref_id);
      IF NOT EXISTS (SELECT 1 FROM public.reconciliation_exceptions WHERE exception_type = 'refund_discrepancy' AND description = v_desc) THEN
        INSERT INTO public.reconciliation_exceptions (exception_type, severity, order_id, payment_id, refund_id, gateway_payment_id, expected_amount_inr, observed_amount_inr, description)
        VALUES ('refund_discrepancy', 'critical', v_ref.order_id, v_ref.payment_id, v_ref.id, v_gw_pay_id, v_ref.amount_inr, (v_amount_paise::NUMERIC / 100.0), v_desc);
      END IF;
      v_exceptions := v_exceptions + 1;
    ELSE
      v_matched := v_matched + 1;
    END IF;
  END LOOP;

  -- Pass 2: Detect PLAZ completed refunds missing at gateway or stuck in processing past SLA
  FOR v_stuck IN
    SELECT r.id, r.order_id, r.payment_id, r.gateway_refund_id, r.amount_inr, r.status, r.updated_at
      FROM public.refunds r
      JOIN public.payments p ON p.id = r.payment_id
     WHERE p.gateway_name = p_gateway_name
       AND (
         (r.status = 'completed' AND r.gateway_refund_id IS NOT NULL AND NOT (r.gateway_refund_id = ANY(v_seen_gw_ids)))
         OR (r.status = 'processing' AND r.updated_at <= NOW() - make_interval(hours => v_sla_hours))
       )
  LOOP
    v_desc := CASE
      WHEN v_stuck.status = 'processing' THEN
        format('[%s] Refund %s stuck in processing beyond %sh SLA.', p_batch_reference, v_stuck.id, v_sla_hours)
      ELSE
        format('[%s] PLAZ completed refund %s (%s) missing in provider batch.', p_batch_reference, v_stuck.id, v_stuck.gateway_refund_id)
    END;
    IF NOT EXISTS (SELECT 1 FROM public.reconciliation_exceptions WHERE exception_type = 'refund_discrepancy' AND description = v_desc) THEN
      INSERT INTO public.reconciliation_exceptions (exception_type, severity, order_id, payment_id, refund_id, expected_amount_inr, description)
      VALUES ('refund_discrepancy', 'high', v_stuck.order_id, v_stuck.payment_id, v_stuck.id, v_stuck.amount_inr, v_desc);
    END IF;
    v_exceptions := v_exceptions + 1;
  END LOOP;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'batch_reference', p_batch_reference,
    'matched_count', v_matched,
    'exception_count', v_exceptions
  );
END;
$$;
REVOKE ALL ON FUNCTION public.reconcile_refund_batch(TEXT, TEXT, JSONB, INTEGER) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.reconcile_refund_batch(TEXT, TEXT, JSONB, INTEGER) TO service_role;

-- 2. Gross-to-net arithmetic verification (read-only; explicit sign contract)
-- Formula: expected_net = gross_captured - gateway_fee - gateway_tax - refunds + adjustments
--          variance     = actual_net_settled - expected_net
CREATE OR REPLACE FUNCTION public.verify_gateway_gross_to_net(
  p_batch_id        UUID,
  p_adjustments_inr NUMERIC DEFAULT 0
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_is_service BOOLEAN := (v_actor IS NULL AND current_role = 'service_role')
                          OR COALESCE(current_setting('request.jwt.claim.role', TRUE), '') = 'service_role';
  v_b          public.gateway_settlement_batches%ROWTYPE;
  v_expected   NUMERIC(14, 2);
  v_variance   NUMERIC(14, 2);
BEGIN
  IF NOT v_is_service THEN
    IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role)) THEN
      RAISE EXCEPTION 'Only service_role, ops admins, or finance managers may verify gross-to-net batches.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  SELECT * INTO v_b FROM public.gateway_settlement_batches WHERE id = p_batch_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Gateway settlement batch not found.' USING ERRCODE = 'P0002';
  END IF;

  v_expected := round(
    v_b.gross_captured_inr
    - v_b.gateway_fee_inr
    - v_b.gateway_tax_inr
    - v_b.refunds_inr
    + COALESCE(p_adjustments_inr, 0),
    2
  );
  v_variance := round(v_b.net_settled_inr - v_expected, 2);

  RETURN jsonb_build_object(
    'ok', TRUE,
    'batch_id', v_b.id,
    'batch_reference', v_b.batch_reference,
    'gross_captured_inr', v_b.gross_captured_inr,
    'gateway_fee_inr', v_b.gateway_fee_inr,
    'gateway_tax_inr', v_b.gateway_tax_inr,
    'refunds_inr', v_b.refunds_inr,
    'adjustments_inr', round(COALESCE(p_adjustments_inr, 0), 2),
    'expected_net_inr', v_expected,
    'actual_net_settled_inr', v_b.net_settled_inr,
    'variance_inr', v_variance,
    'balanced', (v_variance = 0)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.verify_gateway_gross_to_net(UUID, NUMERIC) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_gateway_gross_to_net(UUID, NUMERIC) TO authenticated, service_role;

-- 3. Read-only seller settlement integrity verification
CREATE OR REPLACE FUNCTION public.verify_seller_settlement_integrity(
  p_settlement_id UUID
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor          UUID := (SELECT auth.uid());
  v_is_service     BOOLEAN := (v_actor IS NULL AND current_role = 'service_role')
                              OR COALESCE(current_setting('request.jwt.claim.role', TRUE), '') = 'service_role';
  v_s              public.seller_settlements%ROWTYPE;
  v_payout_ok      BOOLEAN := FALSE;
  v_items_gross    NUMERIC(14, 2) := 0;
  v_items_comm     NUMERIC(14, 2) := 0;
  v_items_fee      NUMERIC(14, 2) := 0;
  v_items_deliv    NUMERIC(14, 2) := 0;
  v_items_ref      NUMERIC(14, 2) := 0;
  v_items_count    INT := 0;
  v_header_ok      BOOLEAN := TRUE;
  v_negative_held  BOOLEAN := TRUE;
  v_ineligible_cnt INT := 0;
BEGIN
  IF NOT v_is_service THEN
    IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role)) THEN
      RAISE EXCEPTION 'Only service_role, ops admins, or finance managers may verify seller settlements.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  SELECT * INTO v_s FROM public.seller_settlements WHERE id = p_settlement_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Seller settlement not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT COALESCE(payout_verified, FALSE) INTO v_payout_ok
    FROM public.sellers WHERE id = v_s.seller_id;

  SELECT
    COUNT(*),
    COALESCE(SUM(gross_item_inr), 0),
    COALESCE(SUM(commission_inr), 0),
    COALESCE(SUM(seller_fee_inr), 0),
    COALESCE(SUM(seller_delivery_share_inr), 0),
    COALESCE(SUM(refund_deducted_inr), 0)
    INTO v_items_count, v_items_gross, v_items_comm, v_items_fee, v_items_deliv, v_items_ref
    FROM public.settlement_items
   WHERE settlement_id = p_settlement_id;

  v_header_ok := (
    round(v_s.gross_order_value_inr, 2) = round(v_items_gross, 2)
    AND round(v_s.commissions_inr, 2) = round(v_items_comm, 2)
    AND round(v_s.seller_platform_fees_inr, 2) = round(v_items_fee, 2)
    AND round(v_s.seller_delivery_shares_inr, 2) = round(v_items_deliv, 2)
  );

  -- Exclude uncaptured, pending_payment, or cancelled orders from release eligibility
  SELECT COUNT(*) INTO v_ineligible_cnt
    FROM public.settlement_items si
    JOIN public.order_items oi ON oi.id = si.order_item_id
    JOIN public.orders o ON o.id = oi.order_id
   WHERE si.settlement_id = p_settlement_id
     AND (
       o.status IN ('pending_payment'::public.order_status, 'cancelled'::public.order_status)
       OR NOT EXISTS (
         SELECT 1 FROM public.payments p
          WHERE p.order_id = o.id
            AND p.status IN ('captured', 'partially_refunded', 'refunded')
       )
     );

  v_negative_held := (v_s.net_payout_inr >= 0 OR v_s.status = 'on_hold');

  RETURN jsonb_build_object(
    'ok', TRUE,
    'settlement_id', v_s.id,
    'settlement_number', v_s.settlement_number,
    'status', v_s.status,
    'items_count', v_items_count,
    'ineligible_items_count', v_ineligible_cnt,
    'net_payout_inr', v_s.net_payout_inr,
    'payout_verified', v_payout_ok,
    'header_matches_items', v_header_ok,
    'negative_properly_held', v_negative_held,
    'refunds_deducted_inr', v_s.refunds_deducted_inr,
    'items_refund_deducted_inr', v_items_ref,
    'eligible_for_release', (v_header_ok AND v_negative_held AND v_payout_ok AND v_ineligible_cnt = 0 AND v_s.net_payout_inr >= 0)
  );
END;
$$;
REVOKE ALL ON FUNCTION public.verify_seller_settlement_integrity(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.verify_seller_settlement_integrity(UUID) TO authenticated, service_role;

DO $$
BEGIN
  IF to_regprocedure('public.reconcile_refund_batch(text,text,jsonb,integer)') IS NULL
     OR to_regprocedure('public.verify_gateway_gross_to_net(uuid,numeric)') IS NULL
     OR to_regprocedure('public.verify_seller_settlement_integrity(uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00037]: one or more Batch F5 RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00037]: refund reconciliation, gross-to-net, and settlement integrity RPCs created.';
END;
$$;

COMMIT;

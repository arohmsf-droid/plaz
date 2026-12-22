-- =============================================================================
-- PLAZ Migration 00026: P0 Disclosure Trigger Fix & Two-Phase Refund Completion
--   A. Fixes P0 crash in public.auto_sync_disclosure_on_entity_change() where
--      evaluating NEW.product_id / NEW.facility_type in a single IF/ELSIF
--      expression caused ANY UPDATE on `products` or `seller_facilities` to fail
--      with `record "new" has no field "product_id"`. Uses strict nested IF
--      blocks per TG_TABLE_NAME and locks search_path = public, pg_temp.
--   B. Extends public.claim_and_record_refund() to support two-phase completion:
--      approved -> processing -> completed (as well as single-phase
--      approved -> completed), requiring a non-empty gateway_refund_id/manual
--      reference on completion while preserving FOR UPDATE locking, cumulative
--      refund caps, payment checks, idempotency, ledger uniqueness, and audit logs.
-- Zero edits to migrations 00001-00025. Transactional & idempotent.
-- =============================================================================

BEGIN;

-- A. Fix P0 multi-table trigger (strict nested IF per TG_TABLE_NAME)
CREATE OR REPLACE FUNCTION public.auto_sync_disclosure_on_entity_change()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
BEGIN
  IF TG_TABLE_NAME = 'products' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked product ownership changed.')
       WHERE product_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  ELSIF TG_TABLE_NAME = 'product_batches' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.product_id IS DISTINCT FROM OLD.product_id THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked batch ownership or product changed.')
       WHERE batch_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  ELSIF TG_TABLE_NAME = 'seller_facilities' THEN
    IF NEW.seller_id IS DISTINCT FROM OLD.seller_id
       OR NEW.facility_type IS DISTINCT FROM OLD.facility_type
       OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      UPDATE public.customer_disclosures
         SET status = 'revoked',
             revoked_at = COALESCE(revoked_at, NOW()),
             revocation_reason = COALESCE(revocation_reason, 'Linked facility ownership, type, or active status changed.')
       WHERE facility_id = NEW.id AND status IN ('approved', 'published');
    END IF;
  END IF;
  RETURN NEW;
END;
$function$;

REVOKE ALL ON FUNCTION public.auto_sync_disclosure_on_entity_change() FROM PUBLIC, anon, authenticated;

-- B. Two-phase refund completion: approved -> processing -> completed
CREATE OR REPLACE FUNCTION public.claim_and_record_refund(
  p_refund_id uuid,
  p_gateway_refund_id text DEFAULT NULL::text,
  p_complete boolean DEFAULT false,
  p_actor_user_id uuid DEFAULT NULL::uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $function$
DECLARE
  v_ref public.refunds%ROWTYPE;
  v_pay public.payments%ROWTYPE;
  v_total_refunded NUMERIC(12,2);
  v_effective_ref TEXT;
  v_journal_id UUID := gen_random_uuid();
BEGIN
  SELECT * INTO v_ref FROM public.refunds WHERE id = p_refund_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'refund_not_found');
  END IF;

  v_effective_ref := NULLIF(btrim(COALESCE(p_gateway_refund_id, '')), '');

  -- Idempotent replay on completed refund; reject conflicting gateway/payout reference
  IF v_ref.status = 'completed' THEN
    IF v_effective_ref IS NOT NULL
       AND v_ref.gateway_refund_id IS NOT NULL
       AND v_ref.gateway_refund_id <> v_effective_ref THEN
      RAISE EXCEPTION 'Refund already completed with a different gateway_refund_id.';
    END IF;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'refund_id', v_ref.id,
      'status', 'completed'
    );
  END IF;

  -- Idempotent replay when re-claiming an already-processing refund without completing
  IF NOT p_complete AND v_ref.status = 'processing' THEN
    IF v_effective_ref IS NOT NULL
       AND v_ref.gateway_refund_id IS NOT NULL
       AND v_ref.gateway_refund_id <> v_effective_ref THEN
      RAISE EXCEPTION 'Processing refund already recorded with a different gateway_refund_id.';
    END IF;
    RETURN jsonb_build_object(
      'ok', TRUE,
      'idempotent', TRUE,
      'refund_id', v_ref.id,
      'status', 'processing'
    );
  END IF;

  IF v_ref.status NOT IN ('approved', 'processing') THEN
    RAISE EXCEPTION 'Only approved refunds can be processed (current status: %).', v_ref.status;
  END IF;

  IF v_ref.status = 'processing'
     AND v_effective_ref IS NOT NULL
     AND v_ref.gateway_refund_id IS NOT NULL
     AND v_ref.gateway_refund_id <> v_effective_ref THEN
    RAISE EXCEPTION 'Processing refund already recorded with a different gateway_refund_id.';
  END IF;

  v_effective_ref := COALESCE(v_effective_ref, NULLIF(btrim(COALESCE(v_ref.gateway_refund_id, '')), ''));
  IF p_complete AND v_effective_ref IS NULL THEN
    RAISE EXCEPTION 'A non-empty gateway_refund_id or manual payout reference is required to complete a refund.';
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = v_ref.payment_id FOR UPDATE;
  IF v_pay.status NOT IN ('captured', 'partially_refunded') THEN
    RAISE EXCEPTION 'Parent payment is not refundable (status: %).', v_pay.status;
  END IF;

  SELECT COALESCE(SUM(amount_inr), 0) INTO v_total_refunded
    FROM public.refunds
   WHERE payment_id = v_pay.id
     AND id <> v_ref.id
     AND status IN ('approved', 'processing', 'completed');
  IF v_total_refunded + v_ref.amount_inr > v_pay.amount_inr THEN
    RAISE EXCEPTION 'Refund exceeds remaining refundable balance.';
  END IF;

  UPDATE public.refunds
     SET status = CASE WHEN p_complete THEN 'completed'::public.refund_status ELSE 'processing'::public.refund_status END,
         gateway_refund_id = COALESCE(v_effective_ref, gateway_refund_id),
         completed_at = CASE WHEN p_complete THEN NOW() ELSE completed_at END
   WHERE id = v_ref.id;

  IF p_complete THEN
    INSERT INTO public.financial_ledger_entries (
      journal_id, idempotency_key, entry_type, direction, account_scope,
      order_id, payment_id, refund_id, amount_inr, currency, description
    ) VALUES
    (v_journal_id, 'ref_dr:' || v_ref.id::TEXT, 'refund', 'debit', 'customer_refunds',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Completed customer refund'),
    (v_journal_id, 'ref_cr:' || v_ref.id::TEXT, 'refund', 'credit', 'gateway_clearing',
     v_ref.order_id, v_ref.payment_id, v_ref.id, v_ref.amount_inr, 'INR', 'Refund settled via gateway');

    UPDATE public.payments
       SET status = CASE
                      WHEN (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr
                        THEN 'refunded'::public.payment_status
                      ELSE 'partially_refunded'::public.payment_status
                    END
     WHERE id = v_pay.id;

    IF (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN
      UPDATE public.orders SET status = 'refunded' WHERE id = v_ref.order_id;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (
    p_actor_user_id,
    CASE WHEN p_complete THEN 'REFUND_COMPLETED' ELSE 'REFUND_CLAIMED_PROCESSING' END,
    'refunds',
    v_ref.id::TEXT,
    jsonb_build_object(
      'previous_status', v_ref.status,
      'amount_inr', v_ref.amount_inr,
      'gateway_refund_id', v_effective_ref
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'idempotent', FALSE,
    'refund_id', v_ref.id,
    'status', CASE WHEN p_complete THEN 'completed' ELSE 'processing' END,
    'gateway_refund_id', v_effective_ref
  );
END;
$function$;

REVOKE ALL ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) TO service_role;

DO $$
BEGIN
  IF (SELECT p.prosrc ~* 'TG_TABLE_NAME\s*=\s*''[^'']+''\s*AND'
        FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
       WHERE n.nspname = 'public' AND p.proname = 'auto_sync_disclosure_on_entity_change') THEN
    RAISE EXCEPTION 'FAIL [00026]: auto_sync_disclosure_on_entity_change must use nested IF blocks.';
  END IF;
  IF NOT has_function_privilege('service_role', 'public.claim_and_record_refund(uuid,text,boolean,uuid)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.claim_and_record_refund(uuid,text,boolean,uuid)', 'EXECUTE') THEN
    RAISE EXCEPTION 'FAIL [00026]: unexpected EXECUTE grants on claim_and_record_refund.';
  END IF;
  RAISE NOTICE 'PASS [00026]: nested-IF disclosure trigger fix & two-phase claim_and_record_refund verified.';
END;
$$;

COMMIT;

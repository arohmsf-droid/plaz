-- =============================================================================
-- PLAZ Rollback Script for Migration 00026 (STANDALONE — NEVER IN bootstrap_all.sql)
-- Safely aborts if any refund is currently in status = 'processing' (because
-- restoring pre-00026 claim_and_record_refund() would block completing them).
-- WARNING: Restoring pre-00026 reintroduces the P0 auto_sync_disclosure_on_entity_change()
-- UPDATE crash on products and seller_facilities. Emergency use only.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM public.refunds WHERE status = 'processing') THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00026]: refunds exist in status=processing; complete or resolve them before rollback.';
  END IF;
END;
$$;

-- Restore exact pre-00026 auto_sync_disclosure_on_entity_change() (from 00015)
CREATE OR REPLACE FUNCTION public.auto_sync_disclosure_on_entity_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
  IF TG_TABLE_NAME = 'products' AND NEW.seller_id IS DISTINCT FROM OLD.seller_id THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked product ownership changed.')
     WHERE product_id = NEW.id AND status IN ('approved', 'published');
  ELSIF TG_TABLE_NAME = 'product_batches'
        AND (NEW.seller_id IS DISTINCT FROM OLD.seller_id OR NEW.product_id IS DISTINCT FROM OLD.product_id) THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked batch ownership or product changed.')
     WHERE batch_id = NEW.id AND status IN ('approved', 'published');
  ELSIF TG_TABLE_NAME = 'seller_facilities'
        AND (NEW.seller_id IS DISTINCT FROM OLD.seller_id
             OR NEW.facility_type IS DISTINCT FROM OLD.facility_type
             OR NEW.is_active IS DISTINCT FROM OLD.is_active) THEN
    UPDATE public.customer_disclosures
       SET status = 'revoked', revoked_at = COALESCE(revoked_at, NOW()),
           revocation_reason = COALESCE(revocation_reason, 'Linked facility ownership, type, or active status changed.')
     WHERE facility_id = NEW.id AND status IN ('approved', 'published');
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.auto_sync_disclosure_on_entity_change() FROM PUBLIC, anon, authenticated;

-- Restore exact pre-00026 claim_and_record_refund() (from 00020)
CREATE OR REPLACE FUNCTION public.claim_and_record_refund(p_refund_id uuid, p_gateway_refund_id text DEFAULT NULL::text, p_complete boolean DEFAULT false, p_actor_user_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_ref public.refunds%ROWTYPE;
  v_pay public.payments%ROWTYPE;
  v_total_refunded NUMERIC(12,2);
  v_journal_id UUID := gen_random_uuid();
BEGIN
  SELECT * INTO v_ref FROM public.refunds WHERE id = p_refund_id FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'refund_not_found');
  END IF;
  IF v_ref.status = 'completed' THEN
    RETURN jsonb_build_object('ok', TRUE, 'idempotent', TRUE, 'status', 'completed');
  END IF;
  IF v_ref.status <> 'approved' THEN
    RAISE EXCEPTION 'Only approved refunds can be processed (current status: %).', v_ref.status;
  END IF;

  SELECT * INTO v_pay FROM public.payments WHERE id = v_ref.payment_id FOR UPDATE;
  IF v_pay.status NOT IN ('captured', 'partially_refunded') THEN
    RAISE EXCEPTION 'Parent payment is not refundable (status: %).', v_pay.status;
  END IF;

  SELECT COALESCE(SUM(amount_inr), 0) INTO v_total_refunded
    FROM public.refunds
   WHERE payment_id = v_pay.id AND id <> v_ref.id AND status IN ('approved', 'processing', 'completed');
  IF v_total_refunded + v_ref.amount_inr > v_pay.amount_inr THEN
    RAISE EXCEPTION 'Refund exceeds remaining refundable balance.';
  END IF;

  UPDATE public.refunds
     SET status = CASE WHEN p_complete THEN 'completed'::public.refund_status ELSE 'processing'::public.refund_status END,
         gateway_refund_id = COALESCE(p_gateway_refund_id, gateway_refund_id),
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
       SET status = CASE WHEN (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN 'refunded'::public.payment_status ELSE 'partially_refunded'::public.payment_status END
     WHERE id = v_pay.id;
    IF (v_total_refunded + v_ref.amount_inr) >= v_pay.amount_inr THEN
      UPDATE public.orders SET status = 'refunded' WHERE id = v_ref.order_id;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (p_actor_user_id, CASE WHEN p_complete THEN 'REFUND_COMPLETED' ELSE 'REFUND_CLAIMED_PROCESSING' END,
    'refunds', v_ref.id::TEXT, jsonb_build_object('amount_inr', v_ref.amount_inr, 'gateway_refund_id', p_gateway_refund_id));

  RETURN jsonb_build_object('ok', TRUE, 'refund_id', v_ref.id, 'status', CASE WHEN p_complete THEN 'completed' ELSE 'processing' END);
END;
$function$;
REVOKE ALL ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_and_record_refund(uuid, text, boolean, uuid) TO service_role;

COMMIT;

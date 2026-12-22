-- =============================================================================
-- PLAZ Rollback Script for Migration 00020 (STANDALONE — NEVER IN bootstrap_all.sql)
-- WARNING: Refuses to drop settlement_items or journal_id if live records exist.
-- =============================================================================

BEGIN;

DO $$
BEGIN
  IF to_regclass('public.settlement_items') IS NOT NULL AND EXISTS (SELECT 1 FROM public.settlement_items) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00020]: settlement_items contains financial reconciliation data.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.financial_ledger_entries WHERE journal_id IS NOT NULL) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00020]: financial_ledger_entries contains double-entry journals.';
  END IF;
  IF EXISTS (SELECT 1 FROM public.seller_settlements WHERE review_decision IS NOT NULL OR hold_reason IS NOT NULL) THEN
    RAISE EXCEPTION 'ROLLBACK ABORT [00020]: seller_settlements contains manual review decisions.';
  END IF;
END;
$$;

DROP TRIGGER IF EXISTS trg_payments_audit ON public.payments;
DROP FUNCTION IF EXISTS public.resolve_held_settlement(UUID, TEXT, TEXT, TEXT, UUID);
DROP FUNCTION IF EXISTS public.generate_seller_settlement(UUID, DATE, DATE, UUID, NUMERIC, NUMERIC, TEXT);
DROP FUNCTION IF EXISTS public.claim_and_record_refund(UUID, TEXT, BOOLEAN, UUID);
DROP FUNCTION IF EXISTS public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID);

DROP TRIGGER IF EXISTS trg_ledger_journal_balanced ON public.financial_ledger_entries;
DROP FUNCTION IF EXISTS public.verify_ledger_journal_balanced();
DROP TRIGGER IF EXISTS trg_seller_settlements_guard ON public.seller_settlements;
DROP FUNCTION IF EXISTS public.guard_seller_settlement_rules();
DROP TABLE IF EXISTS public.settlement_items;
DROP TRIGGER IF EXISTS trg_refunds_integrity ON public.refunds;
DROP FUNCTION IF EXISTS public.validate_refund_integrity();
DROP VIEW IF EXISTS public.customer_payments_view;
DROP TRIGGER IF EXISTS trg_payments_state_machine ON public.payments;
DROP FUNCTION IF EXISTS public.guard_payment_state_machine();

DROP TRIGGER IF EXISTS trg_orders_no_promo ON public.orders;
DROP TRIGGER IF EXISTS trg_rate_rules_no_subsidy ON public.logistics_rate_rules;
DROP TRIGGER IF EXISTS trg_shipments_no_subsidy ON public.logistics_shipments;
DROP TRIGGER IF EXISTS trg_settlements_no_promo ON public.seller_settlements;
DROP FUNCTION IF EXISTS public.enforce_zero_promo_and_subsidy();

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS excl_settlements_no_overlap;
ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_negative_hold;
ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_formula;
ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_no_promo_subsidy;
ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_non_negative_components;
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_no_promo_subsidy;
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_currency_inr;
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_grand_total;
ALTER TABLE public.logistics_rate_rules DROP CONSTRAINT IF EXISTS chk_rate_rules_no_subsidy;
ALTER TABLE public.logistics_shipments DROP CONSTRAINT IF EXISTS chk_shipments_no_subsidy_split;
ALTER TABLE public.seller_commissions DROP CONSTRAINT IF EXISTS chk_commissions_pct_bounds;
ALTER TABLE public.platform_fees DROP CONSTRAINT IF EXISTS chk_platform_fees_pct_bounds;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_positive_amount;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_journal_required;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_entry_type;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_account_scope;
DROP INDEX IF EXISTS uq_ledger_idempotency_key;
DROP INDEX IF EXISTS uq_settlements_payout_reference;
DROP INDEX IF EXISTS uq_payments_gateway_order;
ALTER TABLE public.financial_ledger_entries DROP COLUMN IF EXISTS refund_id;
ALTER TABLE public.financial_ledger_entries DROP COLUMN IF EXISTS idempotency_key;
ALTER TABLE public.financial_ledger_entries DROP COLUMN IF EXISTS journal_id;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS resolved_at;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS reviewed_at;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS reviewed_by;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS resolution_notes;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS review_decision;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS hold_reason;
ALTER TABLE public.seller_settlements DROP COLUMN IF EXISTS created_by;
ALTER TABLE public.order_items DROP COLUMN IF EXISTS delivered_at;
ALTER TABLE public.refunds DROP COLUMN IF EXISTS currency;

COMMIT;

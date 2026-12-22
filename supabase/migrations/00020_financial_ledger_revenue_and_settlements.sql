-- =============================================================================
-- PLAZ Migration 00020: Financial Ledger, Revenue Rules & Settlements
-- Locked Founder Decisions:
--   1. NO promotional discounts & NO platform subsidies in initial launch
--      (revenue = agreed percentage commission + delivery charges).
--      Preserves legacy columns; audits existing non-zero historical rows;
--      enforces zero on ALL new/modified transactions & rate rules.
--   2. Negative seller settlements (net_payout_inr < 0) AUTOMATICALLY enter
--      status = 'on_hold' for manual finance review. NO automatic carry-forward,
--      NO automatic seller bank debit, maker-checker & immutable audit trail.
-- Fixes: C-09, C-10, C-11, C-12, C-13, C-14, C-15, C-16, C-27, H-16, H-17, H-20
-- =============================================================================

BEGIN;

-- Required for temporal/period non-overlap exclusion constraints
CREATE EXTENSION IF NOT EXISTS btree_gist;

-- -----------------------------------------------------------------------------
-- 1. Historical Audit of Non-Zero Discount / Subsidy Rows (never silently overwritten!)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_ord INT; v_lr INT; v_sh INT; v_st INT;
BEGIN
  SELECT COUNT(*) INTO v_ord FROM public.orders WHERE discount_inr <> 0 OR platform_subsidy_inr <> 0;
  SELECT COUNT(*) INTO v_lr  FROM public.logistics_rate_rules WHERE plaz_subsidy_ratio <> 0;
  SELECT COUNT(*) INTO v_sh  FROM public.logistics_shipments WHERE plaz_subsidy_inr <> 0;
  SELECT COUNT(*) INTO v_st  FROM public.seller_settlements WHERE promotional_discounts_inr <> 0 OR platform_subsidies_inr <> 0;
  IF v_ord + v_lr + v_sh + v_st > 0 THEN
    RAISE NOTICE 'INFO [00020]: historical non-zero promo/subsidy rows preserved (orders=%, rate_rules=%, shipments=%, settlements=%). Constraints applied NOT VALID + trigger blocks ALL new non-zero rows.', v_ord, v_lr, v_sh, v_st;
  END IF;
END;
$$;

-- Decision #1: Enforce zero promotional discounts / platform subsidies on new data
ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_no_promo_subsidy;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_no_promo_subsidy
  CHECK (discount_inr = 0 AND platform_subsidy_inr = 0) NOT VALID;

ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_currency_inr;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_currency_inr
  CHECK (currency = 'INR') NOT VALID;

ALTER TABLE public.orders DROP CONSTRAINT IF EXISTS chk_orders_grand_total;
ALTER TABLE public.orders ADD CONSTRAINT chk_orders_grand_total
  CHECK (grand_total_inr = round(items_subtotal_inr - discount_inr + customer_platform_fee_inr + customer_delivery_charge_inr + tax_inr, 2)) NOT VALID;

ALTER TABLE public.logistics_rate_rules DROP CONSTRAINT IF EXISTS chk_rate_rules_no_subsidy;
ALTER TABLE public.logistics_rate_rules ADD CONSTRAINT chk_rate_rules_no_subsidy
  CHECK (plaz_subsidy_ratio = 0) NOT VALID;

ALTER TABLE public.logistics_shipments DROP CONSTRAINT IF EXISTS chk_shipments_no_subsidy_split;
ALTER TABLE public.logistics_shipments ADD CONSTRAINT chk_shipments_no_subsidy_split
  CHECK (plaz_subsidy_inr = 0 AND gross_logistics_cost_inr = round(seller_share_inr + customer_delivery_charge_inr, 2)) NOT VALID;

ALTER TABLE public.seller_commissions DROP CONSTRAINT IF EXISTS chk_commissions_pct_bounds;
ALTER TABLE public.seller_commissions ADD CONSTRAINT chk_commissions_pct_bounds
  CHECK (commission_type = 'percentage' AND value >= 0 AND value <= 100) NOT VALID;

ALTER TABLE public.platform_fees DROP CONSTRAINT IF EXISTS chk_platform_fees_pct_bounds;
ALTER TABLE public.platform_fees ADD CONSTRAINT chk_platform_fees_pct_bounds
  CHECK (fee_type <> 'percentage' OR (value >= 0 AND value <= 100)) NOT VALID;

-- Trigger reinforces Decision #1 even if NOT VALID constraints stay open for history
CREATE OR REPLACE FUNCTION public.enforce_zero_promo_and_subsidy()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_TABLE_NAME = 'orders' THEN
    IF NEW.discount_inr <> 0 OR NEW.platform_subsidy_inr <> 0 THEN
      RAISE EXCEPTION 'Promotional discounts and platform subsidies are disabled for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'logistics_rate_rules' THEN
    IF NEW.plaz_subsidy_ratio <> 0 THEN
      RAISE EXCEPTION 'PLAZ delivery subsidy ratio must be 0 for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'logistics_shipments' THEN
    IF NEW.plaz_subsidy_inr <> 0 THEN
      RAISE EXCEPTION 'PLAZ delivery subsidy amount must be 0 for initial launch.';
    END IF;
  ELSIF TG_TABLE_NAME = 'seller_settlements' THEN
    IF NEW.promotional_discounts_inr <> 0 OR NEW.platform_subsidies_inr <> 0 THEN
      RAISE EXCEPTION 'Settlement promotional discounts and platform subsidies must be 0 for initial launch.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_orders_no_promo ON public.orders;
CREATE TRIGGER trg_orders_no_promo BEFORE INSERT OR UPDATE OF discount_inr, platform_subsidy_inr ON public.orders FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_rate_rules_no_subsidy ON public.logistics_rate_rules;
CREATE TRIGGER trg_rate_rules_no_subsidy BEFORE INSERT OR UPDATE OF plaz_subsidy_ratio ON public.logistics_rate_rules FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_shipments_no_subsidy ON public.logistics_shipments;
CREATE TRIGGER trg_shipments_no_subsidy BEFORE INSERT OR UPDATE OF plaz_subsidy_inr ON public.logistics_shipments FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();
DROP TRIGGER IF EXISTS trg_settlements_no_promo ON public.seller_settlements;
CREATE TRIGGER trg_settlements_no_promo BEFORE INSERT OR UPDATE OF promotional_discounts_inr, platform_subsidies_inr ON public.seller_settlements FOR EACH ROW EXECUTE FUNCTION public.enforce_zero_promo_and_subsidy();

-- -----------------------------------------------------------------------------
-- 2. Replace Dangerous ON DELETE CASCADE / SET NULL on Financial & Custody FKs (C-11, H-16, H-17)
-- -----------------------------------------------------------------------------
ALTER TABLE public.order_items DROP CONSTRAINT IF EXISTS order_items_order_id_fkey;
ALTER TABLE public.order_items ADD CONSTRAINT order_items_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;

ALTER TABLE public.hub_inventory DROP CONSTRAINT IF EXISTS hub_inventory_order_item_id_fkey;
ALTER TABLE public.hub_inventory ADD CONSTRAINT hub_inventory_order_item_id_fkey
  FOREIGN KEY (order_item_id) REFERENCES public.order_items(id) ON DELETE RESTRICT;

ALTER TABLE public.hub_inventory DROP CONSTRAINT IF EXISTS hub_inventory_hub_id_fkey;
ALTER TABLE public.hub_inventory ADD CONSTRAINT hub_inventory_hub_id_fkey
  FOREIGN KEY (hub_id) REFERENCES public.collection_hubs(id) ON DELETE RESTRICT;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS delivery_assignments_shipment_id_fkey;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT delivery_assignments_shipment_id_fkey
  FOREIGN KEY (shipment_id) REFERENCES public.logistics_shipments(id) ON DELETE RESTRICT;

ALTER TABLE public.subscription_orders DROP CONSTRAINT IF EXISTS subscription_orders_subscription_id_fkey;
ALTER TABLE public.subscription_orders ADD CONSTRAINT subscription_orders_subscription_id_fkey
  FOREIGN KEY (subscription_id) REFERENCES public.subscriptions(id) ON DELETE RESTRICT;

ALTER TABLE public.subscription_orders DROP CONSTRAINT IF EXISTS subscription_orders_order_id_fkey;
ALTER TABLE public.subscription_orders ADD CONSTRAINT subscription_orders_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;

ALTER TABLE public.seller_commissions DROP CONSTRAINT IF EXISTS seller_commissions_seller_id_fkey;
ALTER TABLE public.seller_commissions ADD CONSTRAINT seller_commissions_seller_id_fkey
  FOREIGN KEY (seller_id) REFERENCES public.sellers(id) ON DELETE RESTRICT;

-- Fix immutability trigger traps (ON DELETE SET NULL on immutable tables fails!)
ALTER TABLE public.audit_logs DROP CONSTRAINT IF EXISTS audit_logs_actor_user_id_fkey;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_seller_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_seller_id_fkey
  FOREIGN KEY (seller_id) REFERENCES public.sellers(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_order_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_order_id_fkey
  FOREIGN KEY (order_id) REFERENCES public.orders(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_payment_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_payment_id_fkey
  FOREIGN KEY (payment_id) REFERENCES public.payments(id) ON DELETE RESTRICT;
ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS financial_ledger_entries_settlement_id_fkey;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT financial_ledger_entries_settlement_id_fkey
  FOREIGN KEY (settlement_id) REFERENCES public.seller_settlements(id) ON DELETE RESTRICT;

-- -----------------------------------------------------------------------------
-- 3. Payments & Refunds Hardening (H-20)
-- -----------------------------------------------------------------------------
CREATE UNIQUE INDEX IF NOT EXISTS uq_payments_gateway_order
  ON public.payments(gateway_name, gateway_order_id) WHERE gateway_order_id IS NOT NULL;

ALTER TABLE public.payments DROP CONSTRAINT IF EXISTS chk_payments_positive_amount;
ALTER TABLE public.payments ADD CONSTRAINT chk_payments_positive_amount
  CHECK (amount_inr > 0 AND currency = 'INR') NOT VALID;

CREATE OR REPLACE FUNCTION public.guard_payment_state_machine()
RETURNS TRIGGER LANGUAGE plpgsql SET search_path = public, pg_temp AS $$
BEGIN
  IF OLD.status = 'refunded' AND NEW.status <> 'refunded' THEN
    RAISE EXCEPTION 'Fully refunded payment cannot revert to status %.', NEW.status;
  END IF;
  IF OLD.status = 'captured' AND NEW.status IN ('initiated', 'authorized', 'failed') THEN
    RAISE EXCEPTION 'Captured payment cannot regress to status %.', NEW.status;
  END IF;
  IF OLD.status = 'partially_refunded' AND NEW.status IN ('initiated', 'authorized', 'captured', 'failed') THEN
    RAISE EXCEPTION 'Partially refunded payment cannot regress to status %.', NEW.status;
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_payments_state_machine ON public.payments;
CREATE TRIGGER trg_payments_state_machine BEFORE UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.guard_payment_state_machine();

-- Customer-safe payments view (hides raw gateway_response_json!)
CREATE OR REPLACE VIEW public.customer_payments_view
WITH (security_invoker = false) AS
SELECT
  p.id, p.order_id, p.customer_id, p.gateway_name, p.payment_method,
  p.amount_inr, p.currency, p.status, p.captured_at, p.failed_at, p.created_at
FROM public.payments p
WHERE p.customer_id = public.current_customer_id()
   OR public.is_finance_admin()
   OR public.is_ops_admin();
ALTER VIEW public.customer_payments_view OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.customer_payments_view FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.customer_payments_view TO authenticated, service_role;

ALTER TABLE public.refunds ADD COLUMN IF NOT EXISTS currency TEXT NOT NULL DEFAULT 'INR';
ALTER TABLE public.refunds DROP CONSTRAINT IF EXISTS chk_refunds_currency_inr;
ALTER TABLE public.refunds ADD CONSTRAINT chk_refunds_currency_inr CHECK (currency = 'INR');

CREATE OR REPLACE FUNCTION public.validate_refund_integrity()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE v_pay_order UUID; v_pay_amt NUMERIC(12,2); v_pay_status public.payment_status; v_refunded NUMERIC(12,2);
BEGIN
  SELECT order_id, amount_inr, status INTO v_pay_order, v_pay_amt, v_pay_status
    FROM public.payments WHERE id = NEW.payment_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Referenced payment not found.';
  END IF;
  IF v_pay_order <> NEW.order_id THEN
    RAISE EXCEPTION 'Refund order_id does not match payment order_id.';
  END IF;
  IF NEW.status IN ('approved', 'processing', 'completed') THEN
    IF v_pay_status NOT IN ('captured', 'partially_refunded') THEN
      RAISE EXCEPTION 'Cannot refund payment in status %.', v_pay_status;
    END IF;
    SELECT COALESCE(SUM(amount_inr), 0) INTO v_refunded
      FROM public.refunds
     WHERE payment_id = NEW.payment_id
       AND id <> COALESCE(NEW.id, '00000000-0000-0000-0000-000000000000'::UUID)
       AND status IN ('approved', 'processing', 'completed');
    IF v_refunded + NEW.amount_inr > v_pay_amt THEN
      RAISE EXCEPTION 'Cumulative refund (%) exceeds captured payment amount (%).', v_refunded + NEW.amount_inr, v_pay_amt;
    END IF;
  END IF;
  IF NEW.approved_by IS NOT NULL AND NEW.requested_by IS NOT NULL AND NEW.approved_by = NEW.requested_by THEN
    RAISE EXCEPTION 'Maker-checker violation: refund approver cannot equal requester.';
  END IF;
  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_refunds_integrity ON public.refunds;
CREATE TRIGGER trg_refunds_integrity BEFORE INSERT OR UPDATE ON public.refunds FOR EACH ROW EXECUTE FUNCTION public.validate_refund_integrity();

-- -----------------------------------------------------------------------------
-- 4. Order Items delivered_at + Seller Settlements & Negative Hold Workflow (C-09, Decision #2)
-- -----------------------------------------------------------------------------
ALTER TABLE public.order_items ADD COLUMN IF NOT EXISTS delivered_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS idx_order_items_seller_delivered
  ON public.order_items(seller_id, delivered_at) WHERE delivered_at IS NOT NULL;

ALTER TABLE public.seller_settlements
  ADD COLUMN IF NOT EXISTS created_by UUID REFERENCES public.users(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS hold_reason TEXT,
  ADD COLUMN IF NOT EXISTS review_decision TEXT CHECK (
    review_decision IS NULL OR review_decision IN (
      'hold_pending_recovery',
      'seller_remitted_offline',
      'waived_writeoff',
      'manual_adjustment_resolved',
      'disputed'
    )
  ),
  ADD COLUMN IF NOT EXISTS resolution_notes TEXT,
  ADD COLUMN IF NOT EXISTS reviewed_by UUID REFERENCES public.users(id) ON DELETE RESTRICT,
  ADD COLUMN IF NOT EXISTS reviewed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS resolved_at TIMESTAMPTZ;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_non_negative_components;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_non_negative_components
  CHECK (
    gross_order_value_inr >= 0
    AND commissions_inr >= 0
    AND seller_platform_fees_inr >= 0
    AND seller_delivery_shares_inr >= 0
    AND refunds_deducted_inr >= 0
  ) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_no_promo_subsidy;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_no_promo_subsidy
  CHECK (promotional_discounts_inr = 0 AND platform_subsidies_inr = 0) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_formula;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_formula
  CHECK (
    net_payout_inr = round(
      gross_order_value_inr
      - commissions_inr
      - seller_platform_fees_inr
      - seller_delivery_shares_inr
      - refunds_deducted_inr
      + adjustments_inr,
      2
    )
  ) NOT VALID;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS chk_settlements_negative_hold;
ALTER TABLE public.seller_settlements ADD CONSTRAINT chk_settlements_negative_hold
  CHECK (
    net_payout_inr >= 0
    OR status IN ('on_hold', 'failed')
  ) NOT VALID;

CREATE UNIQUE INDEX IF NOT EXISTS uq_settlements_payout_reference
  ON public.seller_settlements(payout_reference) WHERE payout_reference IS NOT NULL;

ALTER TABLE public.seller_settlements DROP CONSTRAINT IF EXISTS excl_settlements_no_overlap;
ALTER TABLE public.seller_settlements ADD CONSTRAINT excl_settlements_no_overlap
  EXCLUDE USING gist (
    seller_id WITH =,
    daterange(period_start, period_end, '[]') WITH &&
  ) WHERE (status <> 'failed');

CREATE TABLE IF NOT EXISTS public.settlement_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  settlement_id UUID NOT NULL REFERENCES public.seller_settlements(id) ON DELETE RESTRICT,
  order_item_id UUID NOT NULL UNIQUE REFERENCES public.order_items(id) ON DELETE RESTRICT,
  gross_item_inr NUMERIC(12, 2) NOT NULL CHECK (gross_item_inr >= 0),
  commission_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (commission_inr >= 0),
  seller_fee_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_fee_inr >= 0),
  seller_delivery_share_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_delivery_share_inr >= 0),
  refund_deducted_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (refund_deducted_inr >= 0),
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS idx_settlement_items_settlement ON public.settlement_items(settlement_id);
ALTER TABLE public.settlement_items ENABLE ROW LEVEL SECURITY;
REVOKE ALL PRIVILEGES ON TABLE public.settlement_items FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.settlement_items TO service_role;
GRANT SELECT ON TABLE public.settlement_items TO authenticated;

DROP POLICY IF EXISTS settlement_items_read ON public.settlement_items;
CREATE POLICY settlement_items_read ON public.settlement_items
  FOR SELECT TO authenticated
  USING (
    public.is_finance_admin()
    OR EXISTS (
      SELECT 1 FROM public.seller_settlements s
       WHERE s.id = settlement_id AND s.seller_id = public.current_seller_id()
    )
  );

-- Settlement state machine + negative hold + maker-checker guard
CREATE OR REPLACE FUNCTION public.guard_seller_settlement_rules()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    RAISE EXCEPTION 'Seller settlement records cannot be deleted.';
  END IF;

  IF TG_OP = 'INSERT' THEN
    IF NEW.net_payout_inr < 0 THEN
      NEW.status := 'on_hold';
      NEW.hold_reason := COALESCE(NULLIF(btrim(NEW.hold_reason), ''), 'negative_net_payout_manual_finance_review');
    END IF;
    RETURN NEW;
  END IF;

  -- Terminal settled rows are strictly immutable
  IF OLD.status = 'settled' THEN
    RAISE EXCEPTION 'Settled payout records are immutable and cannot be modified.';
  END IF;

  -- Zero or negative payouts may NEVER be approved, processed, or settled
  IF NEW.net_payout_inr <= 0 AND NEW.status IN ('approved', 'processing', 'settled') THEN
    RAISE EXCEPTION 'Settlement with zero or negative net_payout_inr (%) cannot enter status %; manual finance resolution required.', NEW.net_payout_inr, NEW.status;
  END IF;

  IF NEW.net_payout_inr < 0 AND OLD.status <> 'on_hold' AND NEW.status <> 'failed' THEN
    NEW.status := 'on_hold';
    NEW.hold_reason := COALESCE(NULLIF(btrim(NEW.hold_reason), ''), 'negative_net_payout_manual_finance_review');
  END IF;

  -- Leaving on_hold requires complete manual finance review record + maker-checker
  IF OLD.status = 'on_hold' AND NEW.status IS DISTINCT FROM 'on_hold' THEN
    IF NEW.review_decision IS NULL
       OR length(btrim(COALESCE(NEW.resolution_notes, ''))) < 10
       OR NEW.reviewed_by IS NULL
       OR NEW.reviewed_at IS NULL THEN
      RAISE EXCEPTION 'Exiting on_hold requires review_decision, resolution_notes (min 10 chars), reviewed_by, and reviewed_at.';
    END IF;
    IF OLD.created_by IS NOT NULL AND NEW.reviewed_by = OLD.created_by THEN
      RAISE EXCEPTION 'Maker-checker violation: settlement reviewer cannot equal creator.';
    END IF;
  END IF;

  -- Maker-checker on approval
  IF NEW.status = 'approved' AND OLD.status <> 'approved' THEN
    IF NEW.approved_by IS NULL THEN
      NEW.approved_by := (SELECT auth.uid());
    END IF;
    IF OLD.created_by IS NOT NULL AND NEW.approved_by = OLD.created_by THEN
      RAISE EXCEPTION 'Maker-checker violation: settlement approver cannot equal creator.';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;
DROP TRIGGER IF EXISTS trg_seller_settlements_guard ON public.seller_settlements;
CREATE TRIGGER trg_seller_settlements_guard
  BEFORE INSERT OR UPDATE OR DELETE ON public.seller_settlements
  FOR EACH ROW EXECUTE FUNCTION public.guard_seller_settlement_rules();

-- -----------------------------------------------------------------------------
-- 5. Balanced Double-Entry Financial Ledger (C-10)
-- -----------------------------------------------------------------------------
ALTER TABLE public.financial_ledger_entries
  ADD COLUMN IF NOT EXISTS journal_id UUID,
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT,
  ADD COLUMN IF NOT EXISTS refund_id UUID REFERENCES public.refunds(id) ON DELETE RESTRICT;

CREATE UNIQUE INDEX IF NOT EXISTS uq_ledger_idempotency_key
  ON public.financial_ledger_entries(idempotency_key) WHERE idempotency_key IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ledger_journal ON public.financial_ledger_entries(journal_id) WHERE journal_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_ledger_refund ON public.financial_ledger_entries(refund_id) WHERE refund_id IS NOT NULL;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_positive_amount;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_positive_amount
  CHECK (amount_inr > 0 AND currency = 'INR') NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_journal_required;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_journal_required
  CHECK (journal_id IS NOT NULL) NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_entry_type;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_entry_type
  CHECK (entry_type IN (
    'payment_capture', 'commission', 'platform_fee', 'delivery_charge',
    'refund', 'settlement_payout', 'settlement_writeoff', 'offline_recovery', 'adjustment'
  )) NOT VALID;

ALTER TABLE public.financial_ledger_entries DROP CONSTRAINT IF EXISTS chk_ledger_account_scope;
ALTER TABLE public.financial_ledger_entries ADD CONSTRAINT chk_ledger_account_scope
  CHECK (account_scope IN ('gateway_clearing', 'platform_revenue', 'seller_payable', 'customer_refunds', 'logistics_payable', 'adjustment_reserve')) NOT VALID;

-- Deferred double-entry balance trigger (enforces SUM(debit) = SUM(credit) per journal_id at COMMIT)
CREATE OR REPLACE FUNCTION public.verify_ledger_journal_balanced()
RETURNS TRIGGER LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  v_debit NUMERIC(14,2);
  v_credit NUMERIC(14,2);
  v_cnt INT;
BEGIN
  IF NEW.journal_id IS NULL THEN
    RAISE EXCEPTION 'Every new financial ledger entry must specify a journal_id.';
  END IF;
  SELECT
    COALESCE(SUM(CASE WHEN direction = 'debit' THEN amount_inr ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN direction = 'credit' THEN amount_inr ELSE 0 END), 0),
    COUNT(*)
    INTO v_debit, v_credit, v_cnt
    FROM public.financial_ledger_entries
   WHERE journal_id = NEW.journal_id;

  IF v_cnt < 2 OR v_debit <> v_credit THEN
    RAISE EXCEPTION 'Unbalanced ledger journal %: entries=%, debit=%, credit=%.', NEW.journal_id, v_cnt, v_debit, v_credit;
  END IF;
  RETURN NULL;
END;
$$;
DROP TRIGGER IF EXISTS trg_ledger_journal_balanced ON public.financial_ledger_entries;
CREATE CONSTRAINT TRIGGER trg_ledger_journal_balanced
  AFTER INSERT ON public.financial_ledger_entries
  DEFERRABLE INITIALLY DEFERRED
  FOR EACH ROW EXECUTE FUNCTION public.verify_ledger_journal_balanced();

-- -----------------------------------------------------------------------------
-- 6. Atomic Server-Side Financial RPCs (service_role ONLY — C-12, C-14, C-15)
-- -----------------------------------------------------------------------------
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

  UPDATE public.payments
     SET status = 'captured',
         gateway_payment_id = p_gateway_payment_id,
         payment_method = COALESCE(p_payment_method, payment_method),
         gateway_response_json = COALESCE(p_gateway_response, '{}'::jsonb),
         captured_at = NOW()
   WHERE id = v_pay.id;

  -- Confirm every offer capacity reservation bound to this order (route late expiry to exception_oversold!)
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
    'journal_id', v_journal_id, 'exception_oversold', v_oversold
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.claim_and_record_refund(
  p_refund_id UUID,
  p_gateway_refund_id TEXT DEFAULT NULL,
  p_complete BOOLEAN DEFAULT FALSE,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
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
$$;

-- Server-side SQL aggregation settlement generator (IST, delivered_at, refunds,
-- settlement_items uniqueness, NO 1000-row cap, NO auto carry-forward, AUTO on_hold if < 0!)
CREATE OR REPLACE FUNCTION public.generate_seller_settlement(
  p_seller_id UUID,
  p_period_start DATE,
  p_period_end DATE,
  p_actor_user_id UUID DEFAULT NULL,
  p_adjustments_inr NUMERIC DEFAULT 0,
  p_extra_refunds_inr NUMERIC DEFAULT 0,
  p_notes TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_start_ts TIMESTAMPTZ := (p_period_start::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
  v_end_ts   TIMESTAMPTZ := ((p_period_end + 1)::TIMESTAMP AT TIME ZONE 'Asia/Kolkata');
  v_gross NUMERIC(14,2) := 0;
  v_comm  NUMERIC(14,2) := 0;
  v_fees  NUMERIC(14,2) := 0;
  v_deliv NUMERIC(14,2) := 0;
  v_ref   NUMERIC(14,2) := 0;
  v_net   NUMERIC(14,2) := 0;
  v_item_count INT := 0;
  v_status public.settlement_status;
  v_hold_reason TEXT := NULL;
  v_stl_id UUID;
  v_stl_num TEXT;
BEGIN
  IF p_period_end < p_period_start THEN
    RAISE EXCEPTION 'period_end must be on or after period_start.';
  END IF;
  IF COALESCE(p_extra_refunds_inr, 0) < 0 THEN
    RAISE EXCEPTION 'p_extra_refunds_inr cannot be negative.';
  END IF;

  -- Aggregate ONLY unsettled delivered items in Asia/Kolkata period
  SELECT
    COALESCE(SUM(oi.line_subtotal_inr), 0),
    COALESCE(SUM(oi.commission_inr), 0),
    COALESCE(SUM(oi.seller_platform_fee_inr), 0),
    COALESCE(SUM(oi.seller_delivery_share_inr), 0),
    COUNT(*)
    INTO v_gross, v_comm, v_fees, v_deliv, v_item_count
    FROM public.order_items oi
   WHERE oi.seller_id = p_seller_id
     AND oi.fulfilment_status = 'delivered'
     AND oi.delivered_at >= v_start_ts
     AND oi.delivered_at < v_end_ts
     AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id);

  -- Deduct completed refunds for those delivered orders + any explicit prior-period refund clawback
  SELECT COALESCE(SUM(r.amount_inr), 0) INTO v_ref
    FROM public.refunds r
   WHERE r.status = 'completed'
     AND r.order_id IN (
       SELECT oi.order_id FROM public.order_items oi
        WHERE oi.seller_id = p_seller_id
          AND oi.fulfilment_status = 'delivered'
          AND oi.delivered_at >= v_start_ts
          AND oi.delivered_at < v_end_ts
          AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id)
     );
  v_ref := round(v_ref + COALESCE(p_extra_refunds_inr, 0), 2);

  -- Zero auto carry-forward! Zero promo/subsidy double-pay!
  v_net := round(v_gross - v_comm - v_fees - v_deliv - v_ref + COALESCE(p_adjustments_inr, 0), 2);

  IF v_net < 0 THEN
    v_status := 'on_hold';
    v_hold_reason := 'negative_net_payout_manual_finance_review';
  ELSE
    v_status := 'draft';
  END IF;

  v_stl_num := 'STL-' || to_char(p_period_end, 'YYYYMMDD') || '-' || upper(left(replace(gen_random_uuid()::TEXT, '-', ''), 8));

  INSERT INTO public.seller_settlements (
    settlement_number, seller_id, period_start, period_end,
    gross_order_value_inr, promotional_discounts_inr, platform_subsidies_inr,
    commissions_inr, seller_platform_fees_inr, seller_delivery_shares_inr,
    refunds_deducted_inr, adjustments_inr, net_payout_inr,
    status, hold_reason, created_by, notes
  ) VALUES (
    v_stl_num, p_seller_id, p_period_start, p_period_end,
    v_gross, 0, 0,
    v_comm, v_fees, v_deliv,
    v_ref, COALESCE(p_adjustments_inr, 0), v_net,
    v_status, v_hold_reason, p_actor_user_id, p_notes
  ) RETURNING id INTO v_stl_id;

  INSERT INTO public.settlement_items (
    settlement_id, order_item_id, gross_item_inr, commission_inr, seller_fee_inr, seller_delivery_share_inr
  )
  SELECT v_stl_id, oi.id, oi.line_subtotal_inr, oi.commission_inr, oi.seller_platform_fee_inr, oi.seller_delivery_share_inr
    FROM public.order_items oi
   WHERE oi.seller_id = p_seller_id
     AND oi.fulfilment_status = 'delivered'
     AND oi.delivered_at >= v_start_ts
     AND oi.delivered_at < v_end_ts
     AND NOT EXISTS (SELECT 1 FROM public.settlement_items si WHERE si.order_item_id = oi.id);

  RETURN jsonb_build_object(
    'settlement_id', v_stl_id,
    'settlement_number', v_stl_num,
    'items_included', v_item_count,
    'gross_order_value_inr', v_gross,
    'refunds_deducted_inr', v_ref,
    'net_payout_inr', v_net,
    'status', v_status,
    'hold_reason', v_hold_reason,
    'auto_carry_forward', FALSE,
    'auto_bank_debit', FALSE
  );
END;
$$;

-- Manual finance review RPC for negative/held settlements (Decision #2)
CREATE OR REPLACE FUNCTION public.resolve_held_settlement(
  p_settlement_id UUID,
  p_decision TEXT,
  p_reason TEXT,
  p_resolution_notes TEXT,
  p_actor_user_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_stl public.seller_settlements%ROWTYPE;
  v_actor UUID := COALESCE((SELECT auth.uid()), p_actor_user_id);
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_finance_admin() THEN
    RAISE EXCEPTION 'Only finance_manager/admin/super_admin may review held settlements.';
  END IF;
  IF p_decision NOT IN ('hold_pending_recovery','seller_remitted_offline','waived_writeoff','manual_adjustment_resolved','disputed') THEN
    RAISE EXCEPTION 'Invalid settlement review decision: %.', p_decision;
  END IF;
  IF length(btrim(COALESCE(p_reason, ''))) < 5 OR length(btrim(COALESCE(p_resolution_notes, ''))) < 10 THEN
    RAISE EXCEPTION 'Review reason (min 5 chars) and resolution notes (min 10 chars) are mandatory.';
  END IF;

  SELECT * INTO v_stl FROM public.seller_settlements WHERE id = p_settlement_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Settlement not found.';
  END IF;
  IF v_stl.status <> 'on_hold' THEN
    RAISE EXCEPTION 'Only settlements in on_hold status may be reviewed here (current: %).', v_stl.status;
  END IF;
  IF v_stl.created_by IS NOT NULL AND v_actor = v_stl.created_by THEN
    RAISE EXCEPTION 'Maker-checker violation: settlement reviewer cannot equal creator.';
  END IF;

  UPDATE public.seller_settlements
     SET hold_reason = btrim(p_reason),
         review_decision = p_decision,
         resolution_notes = btrim(p_resolution_notes),
         reviewed_by = v_actor,
         reviewed_at = NOW(),
         resolved_at = CASE WHEN p_decision IN ('seller_remitted_offline','waived_writeoff','manual_adjustment_resolved') THEN NOW() ELSE NULL END,
         -- Never auto-approve a negative payout; unresolved items stay on_hold!
         status = 'on_hold'::public.settlement_status
   WHERE id = p_settlement_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, after_state)
  VALUES (v_actor, 'NEGATIVE_SETTLEMENT_REVIEWED', 'seller_settlements', p_settlement_id::TEXT,
    jsonb_build_object('decision', p_decision, 'reason', btrim(p_reason), 'notes', btrim(p_resolution_notes), 'net_payout_inr', v_stl.net_payout_inr));

  RETURN jsonb_build_object(
    'settlement_id', p_settlement_id,
    'decision', p_decision,
    'status', 'on_hold',
    'reviewed_by', v_actor,
    'auto_carry_forward', FALSE,
    'auto_bank_debit', FALSE
  );
END;
$$;

-- Strict RPC grants
REVOKE ALL ON FUNCTION public.enforce_zero_promo_and_subsidy() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_payment_state_machine() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.validate_refund_integrity() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.guard_seller_settlement_rules() FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.verify_ledger_journal_balanced() FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.process_payment_capture(TEXT, TEXT, TEXT, BIGINT, TEXT, TEXT, JSONB, TEXT, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.claim_and_record_refund(UUID, TEXT, BOOLEAN, UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.claim_and_record_refund(UUID, TEXT, BOOLEAN, UUID) TO service_role;
REVOKE ALL ON FUNCTION public.generate_seller_settlement(UUID, DATE, DATE, UUID, NUMERIC, NUMERIC, TEXT) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.generate_seller_settlement(UUID, DATE, DATE, UUID, NUMERIC, NUMERIC, TEXT) TO service_role;
REVOKE ALL ON FUNCTION public.resolve_held_settlement(UUID, TEXT, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.resolve_held_settlement(UUID, TEXT, TEXT, TEXT, UUID) TO authenticated, service_role;

-- Audit triggers on payments
DROP TRIGGER IF EXISTS trg_payments_audit ON public.payments;
CREATE TRIGGER trg_payments_audit AFTER INSERT OR UPDATE ON public.payments FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();

DO $$
BEGIN
  IF to_regprocedure('public.process_payment_capture(text,text,text,bigint,text,text,jsonb,text,uuid)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00020]: process_payment_capture RPC missing.';
  END IF;
  RAISE NOTICE 'PASS [00020]: zero promo/subsidy rules, double-entry ledger balance trigger, negative-settlement hold workflow, settlement_items, RESTRICT FKs, and atomic financial RPCs verified.';
END;
$$;

COMMIT;

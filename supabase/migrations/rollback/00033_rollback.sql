-- =============================================================================
-- PLAZ Rollback 00033: Drop-and-Go Proof of Delivery (POD)
-- Restores 00018/00019 OTP-only guard and removes 00033 tables/RPCs.
-- Preserves logistics_shipments, delivery_assignments history, order_evidence,
-- complaints, and audit_logs.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.admin_resolve_delivery_complaint(UUID, public.complaint_status, TEXT);
DROP FUNCTION IF EXISTS public.customer_report_delivery_issue(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.submit_delivery_pod(UUID, UUID, DOUBLE PRECISION, DOUBLE PRECISION, TEXT);
DROP FUNCTION IF EXISTS public.customer_set_delivery_authorisation(UUID, TEXT, TEXT, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, BOOLEAN, UUID);

-- Restore 00018 OTP-only guard trigger
CREATE OR REPLACE FUNCTION public.guard_delivery_assignment_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF (SELECT auth.uid()) IS NOT NULL AND NOT public.is_ops_admin() THEN
    IF TG_OP = 'INSERT' THEN
      RAISE EXCEPTION 'Only operations admins or backend services may create delivery assignments.';
    END IF;
    IF public.is_hub_manager_for(OLD.hub_id) THEN
      IF NEW.partner_payout_inr IS DISTINCT FROM OLD.partner_payout_inr
         OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified THEN
        RAISE EXCEPTION 'Hub managers cannot modify payout amounts or OTP verification status.';
      END IF;
      RETURN NEW;
    END IF;
    IF NEW.shipment_id IS DISTINCT FROM OLD.shipment_id
       OR NEW.delivery_partner_id IS DISTINCT FROM OLD.delivery_partner_id
       OR NEW.assignment_type IS DISTINCT FROM OLD.assignment_type
       OR NEW.hub_id IS DISTINCT FROM OLD.hub_id
       OR NEW.assigned_by IS DISTINCT FROM OLD.assigned_by
       OR NEW.partner_payout_inr IS DISTINCT FROM OLD.partner_payout_inr
       OR NEW.delivery_otp_verified IS DISTINCT FROM OLD.delivery_otp_verified THEN
      RAISE EXCEPTION 'Delivery partners cannot modify assignment identity, payout, or OTP verification fields.';
    END IF;
    IF NEW.status IS DISTINCT FROM OLD.status THEN
      IF NEW.status = 'completed' AND NOT OLD.delivery_otp_verified THEN
        RAISE EXCEPTION 'Assignment cannot be marked completed without server-verified delivery OTP.';
      END IF;
      IF NOT (
        (OLD.status = 'assigned' AND NEW.status IN ('accepted', 'cancelled'))
        OR (OLD.status = 'accepted' AND NEW.status IN ('picked_up', 'cancelled'))
        OR (OLD.status = 'picked_up' AND NEW.status IN ('in_transit', 'failed'))
        OR (OLD.status = 'in_transit' AND NEW.status IN ('completed', 'failed'))
      ) THEN
        RAISE EXCEPTION 'Invalid delivery assignment transition from % to %.', OLD.status, NEW.status;
      END IF;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

ALTER TABLE public.delivery_assignments DROP CONSTRAINT IF EXISTS chk_assignment_completed_otp;
ALTER TABLE public.delivery_assignments ADD CONSTRAINT chk_assignment_completed_otp
  CHECK (status <> 'completed' OR (delivery_otp_verified = TRUE AND completed_at IS NOT NULL)) NOT VALID;

ALTER TABLE public.delivery_assignments
  DROP COLUMN IF EXISTS pod_record_id,
  DROP COLUMN IF EXISTS pod_verified;

DROP POLICY IF EXISTS delivery_pod_read ON public.delivery_pod_records;
DROP TABLE IF EXISTS public.delivery_pod_records;

DROP POLICY IF EXISTS delivery_auth_read ON public.customer_delivery_authorisations;
DROP TABLE IF EXISTS public.customer_delivery_authorisations;

DO $$
BEGIN
  IF to_regclass('public.delivery_pod_records') IS NOT NULL
     OR to_regclass('public.customer_delivery_authorisations') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00033 rollback]: POD tables still exist.';
  END IF;
  RAISE NOTICE 'PASS [00033 rollback]: Drop-and-Go POD objects removed and 00018/00019 OTP guard restored.';
END;
$$;

COMMIT;

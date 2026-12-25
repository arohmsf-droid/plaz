-- =============================================================================
-- Rollback for PLAZ Migration 00046: Critical Workflow Completion (F12.10)
-- Local rollback script ONLY — NOT executed against Staging or Production.
-- =============================================================================

BEGIN;

REVOKE SELECT (lifecycle_status) ON public.products FROM anon;

-- Restore 00020 customer_payments_view (without expires_at)
DROP VIEW IF EXISTS public.customer_payments_view;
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

DROP VIEW IF EXISTS public.public_product_images;

DROP TRIGGER IF EXISTS trg_fg_auto_build_revision ON public.order_fulfilment_groups;
DROP FUNCTION IF EXISTS public.trg_fg_auto_build_revision();

-- Restore 00018 shipments_read RLS policy (without partner_assigned_to_shipment)
DROP POLICY IF EXISTS shipments_read ON public.logistics_shipments;
CREATE POLICY shipments_read ON public.logistics_shipments
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.is_hub_manager_for(origin_hub_id)
    OR public.is_hub_manager_for(destination_hub_id)
    OR public.has_role('support_agent')
  );

COMMIT;

-- =============================================================================
-- PLAZ Migration 00046: Critical Workflow Completion (F12.10)
-- Local implementation ONLY — NOT applied to Staging or Production.
--
-- Remediates F12.9 / F12.10 findings:
--   1. DEF-09: Add partner_assigned_to_shipment(id) to shipments_read RLS policy
--      so approved, assigned delivery partners can read assigned shipments.
--   2. DEF-10: Auto-trigger build_order_revision_if_ready(order_id) when all
--      order_fulfilment_groups for an order have left 'pending'.
--   3. DEF-11: Safe public_product_images view exposing only approved & clean
--      published images without exposing review_status, scan_status, or
--      private storage_path to anon users.
--   4. DEF-21: Expose expires_at on customer_payments_view (read-only).
--   5. DEF-04 companion: Grant anon SELECT on public products.lifecycle_status.
--
-- Zero changes to migrations 00001–00045.
-- =============================================================================

BEGIN;

-- 1. DEF-09: Allow assigned active delivery partners to read logistics_shipments
DROP POLICY IF EXISTS shipments_read ON public.logistics_shipments;
CREATE POLICY shipments_read ON public.logistics_shipments
  FOR SELECT TO authenticated
  USING (
    seller_id = public.current_seller_id()
    OR public.partner_assigned_to_shipment(id)
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.is_hub_manager_for(origin_hub_id)
    OR public.is_hub_manager_for(destination_hub_id)
    OR public.has_role('support_agent')
  );

-- 2. DEF-10: Auto-build order revision once all fulfilment groups respond
CREATE OR REPLACE FUNCTION public.trg_fg_auto_build_revision()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pending_count INTEGER;
  v_exception_count INTEGER;
BEGIN
  IF NEW.acceptance_status IS NOT DISTINCT FROM OLD.acceptance_status THEN
    RETURN NEW;
  END IF;

  IF NEW.acceptance_status::text NOT IN ('accepted', 'partially_accepted', 'rejected', 'cancelled_refunded') THEN
    RETURN NEW;
  END IF;

  SELECT COUNT(*) INTO v_pending_count
    FROM public.order_fulfilment_groups fg
   WHERE fg.order_id = NEW.order_id
     AND fg.acceptance_status = 'pending'::public.acceptance_status;

  IF v_pending_count > 0 THEN
    RETURN NEW;
  END IF;

  -- Only create a revision when at least one group was partially accepted or rejected
  SELECT COUNT(*) INTO v_exception_count
    FROM public.order_fulfilment_groups fg
   WHERE fg.order_id = NEW.order_id
     AND fg.acceptance_status::text IN ('partially_accepted', 'rejected', 'cancelled_refunded');

  IF v_exception_count > 0 THEN
    PERFORM public.build_order_revision_if_ready(NEW.order_id);
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_fg_auto_build_revision() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_fg_auto_build_revision ON public.order_fulfilment_groups;
CREATE TRIGGER trg_fg_auto_build_revision
  AFTER UPDATE OF acceptance_status ON public.order_fulfilment_groups
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_fg_auto_build_revision();

-- 3. DEF-11: Safe public_product_images view (no review_status, scan_status, or storage_path)
CREATE OR REPLACE VIEW public.public_product_images
WITH (security_invoker = false) AS
SELECT
  pi.id,
  pi.product_id,
  pi.published_bucket,
  pi.published_path,
  pi.thumbnail_path,
  pi.alt_text,
  pi.image_role,
  pi.is_primary,
  pi.sort_order,
  pi.width_px,
  pi.height_px,
  pi.published_at
FROM public.product_images pi
WHERE pi.review_status = 'approved'::public.media_review_status
  AND pi.scan_status = 'clean'::public.media_scan_status
  AND pi.published_path IS NOT NULL;

ALTER VIEW public.public_product_images OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.public_product_images FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_product_images TO anon, authenticated, service_role;

-- 4. DEF-21: Expose expires_at on customer_payments_view
CREATE OR REPLACE VIEW public.customer_payments_view
WITH (security_invoker = false) AS
SELECT
  p.id,
  p.order_id,
  p.customer_id,
  p.gateway_name,
  p.payment_method,
  p.amount_inr,
  p.currency,
  p.status,
  p.captured_at,
  p.failed_at,
  p.created_at,
  p.expires_at
FROM public.payments p
WHERE p.customer_id = public.current_customer_id()
   OR public.is_finance_admin()
   OR public.is_ops_admin();

ALTER VIEW public.customer_payments_view OWNER TO postgres;
REVOKE ALL PRIVILEGES ON TABLE public.customer_payments_view FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.customer_payments_view TO authenticated, service_role;

-- 5. DEF-04 companion: Allow anon storefront to read public lifecycle_status
GRANT SELECT (lifecycle_status) ON public.products TO anon;

COMMIT;

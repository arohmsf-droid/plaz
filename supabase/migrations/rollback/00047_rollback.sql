-- =============================================================================
-- Rollback for PLAZ Migration 00047: P1 Workflow Completion & Integration (F12.15)
-- Local rollback script ONLY — NOT executed against Staging or Production.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.register_seller_application(
  TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT, TEXT
);

DROP FUNCTION IF EXISTS public.review_seller_document(UUID, TEXT, TEXT);

-- Restore 00031 order_revisions_read policy (without seller_has_order)
DROP POLICY IF EXISTS order_revisions_read ON public.order_revisions;
CREATE POLICY order_revisions_read ON public.order_revisions
  FOR SELECT
  TO authenticated
  USING (
    public.customer_owns_order(order_id)
    OR public.is_ops_admin()
    OR public.is_finance_admin()
    OR public.has_role('support_agent'::public.plaz_role)
  );

COMMIT;

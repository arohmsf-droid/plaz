-- =============================================================================
-- Rollback for PLAZ Migration 00045: Notification Producers & Idempotency
-- Local rollback script ONLY — NOT executed against Staging or Production.
-- =============================================================================

BEGIN;

DROP TRIGGER IF EXISTS trg_inventory_notify_low_stock ON public.inventory;
DROP TRIGGER IF EXISTS trg_recon_notify_created ON public.reconciliation_exceptions;
DROP TRIGGER IF EXISTS trg_complaints_notify_created ON public.complaints;
DROP TRIGGER IF EXISTS trg_partners_notify_registered ON public.delivery_partners;
DROP TRIGGER IF EXISTS trg_products_notify_status ON public.products;
DROP TRIGGER IF EXISTS trg_sellers_notify_events ON public.sellers;
DROP TRIGGER IF EXISTS trg_fg_notify_created ON public.order_fulfilment_groups;
DROP TRIGGER IF EXISTS trg_orders_notify_placed ON public.orders;

DROP FUNCTION IF EXISTS public.trg_notify_inventory_low_stock();
DROP FUNCTION IF EXISTS public.trg_notify_reconciliation_exception();
DROP FUNCTION IF EXISTS public.trg_notify_complaint_created();
DROP FUNCTION IF EXISTS public.trg_notify_partner_registered();
DROP FUNCTION IF EXISTS public.trg_notify_product_status();
DROP FUNCTION IF EXISTS public.trg_notify_seller_events();
DROP FUNCTION IF EXISTS public.trg_notify_fulfilment_group_created();
DROP FUNCTION IF EXISTS public.trg_notify_order_placed();

DROP FUNCTION IF EXISTS public.mark_all_notifications_read();
DROP FUNCTION IF EXISTS public.notify_active_admins(TEXT, TEXT, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, JSONB);
DROP FUNCTION IF EXISTS public.emit_notification(UUID, TEXT, TEXT, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ);

-- Restore 00014 guard_notification_update_columns()
CREATE OR REPLACE FUNCTION public.guard_notification_update_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.is_admin() THEN
    IF NEW.id IS DISTINCT FROM OLD.id
       OR NEW.user_id IS DISTINCT FROM OLD.user_id
       OR NEW.channel IS DISTINCT FROM OLD.channel
       OR NEW.title IS DISTINCT FROM OLD.title
       OR NEW.body IS DISTINCT FROM OLD.body
       OR NEW.data_json IS DISTINCT FROM OLD.data_json
       OR NEW.sent_at IS DISTINCT FROM OLD.sent_at
       OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
      RAISE EXCEPTION 'Users may only update read_at on their own notifications.';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.guard_notification_update_columns() FROM PUBLIC, anon, authenticated;

DROP INDEX IF EXISTS public.idx_notifications_user_category_created;
DROP INDEX IF EXISTS public.uq_notifications_user_idempotency;

ALTER TABLE public.notifications
  DROP COLUMN IF EXISTS expires_at,
  DROP COLUMN IF EXISTS idempotency_key,
  DROP COLUMN IF EXISTS deep_link,
  DROP COLUMN IF EXISTS entity_id,
  DROP COLUMN IF EXISTS entity_type,
  DROP COLUMN IF EXISTS category,
  DROP COLUMN IF EXISTS event_type;

COMMIT;

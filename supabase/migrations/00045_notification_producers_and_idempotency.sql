-- =============================================================================
-- PLAZ Migration 00045: Notification Producers, Idempotency & Mark-All-Read (F12.7)
-- Local implementation ONLY — NOT applied to Staging or Production.
--
-- Reuses existing public.notifications table, RLS policies (00007), and
-- column-update guard (00014). Preserves all existing RPC producers from
-- migrations 00030–00033 and 00043–00044.
-- Zero external providers activated (push/email/sms/whatsapp remain disabled).
-- Zero changes to migrations 00001–00044.
-- =============================================================================

BEGIN;

-- 1. Additive nullable metadata columns on public.notifications
ALTER TABLE public.notifications
  ADD COLUMN IF NOT EXISTS event_type TEXT,
  ADD COLUMN IF NOT EXISTS category TEXT
    CHECK (category IS NULL OR category IN (
      'order', 'fulfilment', 'delivery', 'inventory',
      'product_review', 'seller_review', 'partner_review',
      'complaint', 'reconciliation', 'security', 'account'
    )),
  ADD COLUMN IF NOT EXISTS entity_type TEXT,
  ADD COLUMN IF NOT EXISTS entity_id UUID,
  ADD COLUMN IF NOT EXISTS deep_link TEXT,
  ADD COLUMN IF NOT EXISTS idempotency_key TEXT,
  ADD COLUMN IF NOT EXISTS expires_at TIMESTAMPTZ;

CREATE UNIQUE INDEX IF NOT EXISTS uq_notifications_user_idempotency
  ON public.notifications (user_id, idempotency_key)
  WHERE idempotency_key IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_notifications_user_category_created
  ON public.notifications (user_id, category, created_at DESC);

-- 2. Extend 00014 column guard so non-admins may ONLY update read_at
CREATE OR REPLACE FUNCTION public.guard_notification_update_columns()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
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
       OR NEW.created_at IS DISTINCT FROM OLD.created_at
       OR NEW.event_type IS DISTINCT FROM OLD.event_type
       OR NEW.category IS DISTINCT FROM OLD.category
       OR NEW.entity_type IS DISTINCT FROM OLD.entity_type
       OR NEW.entity_id IS DISTINCT FROM OLD.entity_id
       OR NEW.deep_link IS DISTINCT FROM OLD.deep_link
       OR NEW.idempotency_key IS DISTINCT FROM OLD.idempotency_key
       OR NEW.expires_at IS DISTINCT FROM OLD.expires_at THEN
      RAISE EXCEPTION 'Users may only update read_at on their own notifications.'
        USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.guard_notification_update_columns() FROM PUBLIC, anon, authenticated;

-- 3. Server-only idempotent notification emitter (NEVER exposed to clients)
CREATE OR REPLACE FUNCTION public.emit_notification(
  p_user_id UUID,
  p_event_type TEXT,
  p_category TEXT,
  p_title TEXT,
  p_body TEXT,
  p_entity_type TEXT DEFAULT NULL,
  p_entity_id UUID DEFAULT NULL,
  p_deep_link TEXT DEFAULT NULL,
  p_idempotency_key TEXT DEFAULT NULL,
  p_data_json JSONB DEFAULT '{}'::jsonb,
  p_expires_at TIMESTAMPTZ DEFAULT NULL
)
RETURNS UUID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_id UUID;
  v_meta JSONB;
BEGIN
  IF p_user_id IS NULL OR NULLIF(btrim(COALESCE(p_title, '')), '') IS NULL THEN
    RETURN NULL;
  END IF;

  v_meta := COALESCE(p_data_json, '{}'::jsonb) || jsonb_strip_nulls(jsonb_build_object(
    'event_type', p_event_type,
    'category', p_category,
    'entity_type', p_entity_type,
    'entity_id', p_entity_id,
    'deep_link', p_deep_link
  ));

  INSERT INTO public.notifications (
    user_id, channel, event_type, category, title, body,
    entity_type, entity_id, deep_link, idempotency_key,
    data_json, expires_at
  ) VALUES (
    p_user_id, 'in_app', p_event_type, p_category, btrim(p_title), COALESCE(btrim(p_body), ''),
    p_entity_type, p_entity_id, p_deep_link, p_idempotency_key,
    v_meta, p_expires_at
  )
  ON CONFLICT (user_id, idempotency_key) WHERE idempotency_key IS NOT NULL
  DO NOTHING
  RETURNING id INTO v_id;

  RETURN v_id;
END;
$$;

REVOKE ALL ON FUNCTION public.emit_notification(
  UUID, TEXT, TEXT, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ
) FROM PUBLIC, anon, authenticated;

-- 4. Server-only fan-out helper for active admins
CREATE OR REPLACE FUNCTION public.notify_active_admins(
  p_event_type TEXT,
  p_category TEXT,
  p_title TEXT,
  p_body TEXT,
  p_entity_type TEXT DEFAULT NULL,
  p_entity_id UUID DEFAULT NULL,
  p_deep_link TEXT DEFAULT NULL,
  p_idempotency_prefix TEXT DEFAULT NULL,
  p_data_json JSONB DEFAULT '{}'::jsonb
)
RETURNS INTEGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_admin_user_id UUID;
  v_count INTEGER := 0;
  v_emitted UUID;
BEGIN
  FOR v_admin_user_id IN
    SELECT DISTINCT ur.user_id
      FROM public.user_roles ur
     WHERE ur.role::text IN ('super_admin', 'admin', 'ops_manager')
  LOOP
    v_emitted := public.emit_notification(
      v_admin_user_id,
      p_event_type,
      p_category,
      p_title,
      p_body,
      p_entity_type,
      p_entity_id,
      p_deep_link,
      CASE WHEN p_idempotency_prefix IS NOT NULL THEN p_idempotency_prefix || ':' || v_admin_user_id::text ELSE NULL END,
      p_data_json,
      NULL
    );
    IF v_emitted IS NOT NULL THEN
      v_count := v_count + 1;
    END IF;
  END LOOP;
  RETURN v_count;
END;
$$;

REVOKE ALL ON FUNCTION public.notify_active_admins(
  TEXT, TEXT, TEXT, TEXT, TEXT, UUID, TEXT, TEXT, JSONB
) FROM PUBLIC, anon, authenticated;

-- 5. Authenticated RPC: mark all of the caller's unread notifications as read
CREATE OR REPLACE FUNCTION public.mark_all_notifications_read()
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid UUID := auth.uid();
  v_updated INTEGER;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Authentication required.' USING ERRCODE = '42501';
  END IF;

  UPDATE public.notifications
     SET read_at = NOW()
   WHERE user_id = v_uid
     AND read_at IS NULL;

  GET DIAGNOSTICS v_updated = ROW_COUNT;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'updated_count', v_updated,
    'read_at', NOW()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.mark_all_notifications_read() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.mark_all_notifications_read() TO authenticated;

-- 6. Event-driven trigger producers (idempotent, fixed search_path, non-recursive)

-- 6a. Order placed -> Customer
CREATE OR REPLACE FUNCTION public.trg_notify_order_placed()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id UUID;
BEGIN
  SELECT c.user_id INTO v_user_id FROM public.customers c WHERE c.id = NEW.customer_id;
  IF v_user_id IS NOT NULL THEN
    PERFORM public.emit_notification(
      v_user_id,
      'order.placed',
      'order',
      'Order placed',
      'Your order ' || COALESCE(NEW.order_number, LEFT(NEW.id::text, 8)) || ' has been received.',
      'order',
      NEW.id,
      '/orders',
      'order.placed:' || NEW.id::text,
      jsonb_build_object('order_number', NEW.order_number)
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_order_placed() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_orders_notify_placed ON public.orders;
CREATE TRIGGER trg_orders_notify_placed
  AFTER INSERT ON public.orders
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_order_placed();

-- 6b. New fulfilment group -> Seller
CREATE OR REPLACE FUNCTION public.trg_notify_fulfilment_group_created()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_user_id UUID;
BEGIN
  SELECT s.user_id INTO v_user_id FROM public.sellers s WHERE s.id = NEW.seller_id;
  IF v_user_id IS NOT NULL THEN
    PERFORM public.emit_notification(
      v_user_id,
      'order.new_fulfilment_group',
      'fulfilment',
      'New order awaiting response',
      'A new order fulfilment request requires your acceptance decision.',
      'order_fulfilment_group',
      NEW.id,
      '/seller/acceptance',
      'fg.created:' || NEW.id::text,
      jsonb_build_object('order_id', NEW.order_id)
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_fulfilment_group_created() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_fg_notify_created ON public.order_fulfilment_groups;
CREATE TRIGGER trg_fg_notify_created
  AFTER INSERT ON public.order_fulfilment_groups
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_fulfilment_group_created();

-- 6c. Seller registration & status change -> Admins / Seller
CREATE OR REPLACE FUNCTION public.trg_notify_seller_events()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' THEN
    PERFORM public.notify_active_admins(
      'admin.seller_registered',
      'seller_review',
      'New seller registration',
      'Seller "' || COALESCE(NEW.business_name, LEFT(NEW.id::text, 8)) || '" registered and awaits review.',
      'seller',
      NEW.id,
      '/admin/sellers',
      'seller.registered:' || NEW.id::text,
      jsonb_build_object('status', NEW.status::text)
    );
  ELSIF TG_OP = 'UPDATE' AND (
    NEW.status IS DISTINCT FROM OLD.status
    OR NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
  ) THEN
    PERFORM public.emit_notification(
      NEW.user_id,
      'seller.status_changed',
      'seller_review',
      'Seller account status updated',
      CASE
        WHEN NEW.lifecycle_status::text = 'more_info_required'
          AND NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
        THEN 'Additional information is required for your seller KYC review.'
        ELSE 'Your seller account status changed to ' || replace(NEW.status::text, '_', ' ') || '.'
      END,
      'seller',
      NEW.id,
      '/seller/kyc',
      'seller.status:' || NEW.id::text || ':' || NEW.status::text || ':' || COALESCE(NEW.lifecycle_status::text, 'none'),
      jsonb_build_object(
        'from_status', OLD.status::text,
        'to_status', NEW.status::text,
        'lifecycle_status', NEW.lifecycle_status::text
      )
    );
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_seller_events() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_sellers_notify_events ON public.sellers;
CREATE TRIGGER trg_sellers_notify_events
  AFTER INSERT OR UPDATE OF status, lifecycle_status ON public.sellers
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_seller_events();

-- 6d. Product review transitions -> Seller / Admins
CREATE OR REPLACE FUNCTION public.trg_notify_product_status()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_seller_user_id UUID;
  v_approval TEXT := NEW.approval_status::text;
  v_lifecycle TEXT := NEW.lifecycle_status::text;
BEGIN
  IF NEW.approval_status IS NOT DISTINCT FROM OLD.approval_status
     AND NEW.lifecycle_status IS NOT DISTINCT FROM OLD.lifecycle_status THEN
    RETURN NEW;
  END IF;

  IF NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status
     AND v_lifecycle IN ('submitted', 'under_review') THEN
    PERFORM public.notify_active_admins(
      'admin.product_submitted',
      'product_review',
      'Product submitted for review',
      'Product "' || COALESCE(NEW.name, LEFT(NEW.id::text, 8)) || '" requires admin review.',
      'product',
      NEW.id,
      '/admin/products',
      'product.submitted:' || NEW.id::text || ':' || v_lifecycle,
      jsonb_build_object('lifecycle_status', v_lifecycle, 'approval_status', v_approval)
    );
  END IF;

  IF (NEW.approval_status IS DISTINCT FROM OLD.approval_status AND v_approval IN ('approved', 'rejected', 'revoked'))
     OR (NEW.lifecycle_status IS DISTINCT FROM OLD.lifecycle_status AND v_lifecycle IN ('published', 'paused', 'rejected', 'delisted', 'archived')) THEN
    SELECT s.user_id INTO v_seller_user_id FROM public.sellers s WHERE s.id = NEW.seller_id;
    IF v_seller_user_id IS NOT NULL THEN
      PERFORM public.emit_notification(
        v_seller_user_id,
        'product.review_status_changed',
        'product_review',
        'Product review updated',
        'Product "' || COALESCE(NEW.name, LEFT(NEW.id::text, 8)) || '" updated (approval: ' || replace(v_approval, '_', ' ') || ', lifecycle: ' || replace(v_lifecycle, '_', ' ') || ').',
        'product',
        NEW.id,
        '/seller/products',
        'product.status:' || NEW.id::text || ':' || v_approval || ':' || v_lifecycle,
        jsonb_build_object('approval_status', v_approval, 'lifecycle_status', v_lifecycle)
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_product_status() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_products_notify_status ON public.products;
CREATE TRIGGER trg_products_notify_status
  AFTER UPDATE OF approval_status, lifecycle_status ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_product_status();

-- 6e. Delivery partner registration -> Admins
CREATE OR REPLACE FUNCTION public.trg_notify_partner_registered()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.notify_active_admins(
    'admin.partner_registered',
    'partner_review',
    'New delivery partner registration',
    'Partner ' || COALESCE(NEW.partner_code, LEFT(NEW.id::text, 8)) || ' registered and awaits KYC review.',
    'delivery_partner',
    NEW.id,
    '/admin/delivery-partners',
    'partner.registered:' || NEW.id::text,
    jsonb_build_object('partner_code', NEW.partner_code, 'status', NEW.status::text)
  );
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_partner_registered() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_partners_notify_registered ON public.delivery_partners;
CREATE TRIGGER trg_partners_notify_registered
  AFTER INSERT ON public.delivery_partners
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_partner_registered();

-- 6f. Delivery/order complaints -> Admins + Customer
CREATE OR REPLACE FUNCTION public.trg_notify_complaint_created()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_customer_user_id UUID;
BEGIN
  PERFORM public.notify_active_admins(
    'admin.delivery_complaint',
    'complaint',
    'New complaint: ' || COALESCE(NEW.ticket_number, LEFT(NEW.id::text, 8)),
    LEFT(COALESCE(NEW.subject, 'Customer complaint received'), 160),
    'complaint',
    NEW.id,
    '/admin/disputes',
    'complaint.admin:' || NEW.id::text,
    jsonb_build_object('category', NEW.category, 'priority', NEW.priority)
  );

  IF NEW.customer_id IS NOT NULL THEN
    SELECT c.user_id INTO v_customer_user_id FROM public.customers c WHERE c.id = NEW.customer_id;
    IF v_customer_user_id IS NOT NULL THEN
      PERFORM public.emit_notification(
        v_customer_user_id,
        'delivery.complaint_received',
        'complaint',
        'Complaint received',
        'We received ticket ' || COALESCE(NEW.ticket_number, LEFT(NEW.id::text, 8)) || ' and our team is reviewing it.',
        'complaint',
        NEW.id,
        '/orders',
        'complaint.customer:' || NEW.id::text,
        jsonb_build_object('ticket_number', NEW.ticket_number, 'category', NEW.category)
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_complaint_created() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_complaints_notify_created ON public.complaints;
CREATE TRIGGER trg_complaints_notify_created
  AFTER INSERT ON public.complaints
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_complaint_created();

-- 6g. Reconciliation exception -> Admins
CREATE OR REPLACE FUNCTION public.trg_notify_reconciliation_exception()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  PERFORM public.notify_active_admins(
    'admin.reconciliation_exception',
    'reconciliation',
    'Reconciliation exception raised',
    'Type: ' || replace(NEW.exception_type, '_', ' ') || ' (severity: ' || NEW.severity || ').',
    'reconciliation_exception',
    NEW.id,
    '/admin/reports',
    'recon.exception:' || NEW.id::text,
    jsonb_build_object('exception_type', NEW.exception_type, 'severity', NEW.severity)
  );
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_reconciliation_exception() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_recon_notify_created ON public.reconciliation_exceptions;
CREATE TRIGGER trg_recon_notify_created
  AFTER INSERT ON public.reconciliation_exceptions
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_reconciliation_exception();

-- 6h. Low inventory threshold crossing -> Seller
CREATE OR REPLACE FUNCTION public.trg_notify_inventory_low_stock()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_seller_user_id UUID;
BEGIN
  IF OLD.available_quantity > OLD.low_stock_threshold
     AND NEW.available_quantity <= NEW.low_stock_threshold THEN
    SELECT s.user_id INTO v_seller_user_id FROM public.sellers s WHERE s.id = NEW.seller_id;
    IF v_seller_user_id IS NOT NULL THEN
      PERFORM public.emit_notification(
        v_seller_user_id,
        'inventory.low_stock',
        'inventory',
        'Low stock alert',
        'Available stock dropped to ' || NEW.available_quantity || ' unit(s) (threshold: ' || NEW.low_stock_threshold || ').',
        'inventory',
        NEW.id,
        '/seller/inventory',
        'inventory.low:' || NEW.product_id::text || ':' || to_char(NOW(), 'YYYY-MM-DD'),
        jsonb_build_object('product_id', NEW.product_id, 'available_quantity', NEW.available_quantity)
      );
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.trg_notify_inventory_low_stock() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_inventory_notify_low_stock ON public.inventory;
CREATE TRIGGER trg_inventory_notify_low_stock
  AFTER UPDATE OF available_quantity ON public.inventory
  FOR EACH ROW
  EXECUTE FUNCTION public.trg_notify_inventory_low_stock();

COMMIT;

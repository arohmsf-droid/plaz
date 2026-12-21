-- =============================================================================
-- PLAZ Migration 00014: Notification Update Column Guard (Narrowly Scoped)
--
-- Security behaviour:
--   - Applies ONLY on BEFORE UPDATE (does not affect INSERT or SELECT).
--   - Non-admin authenticated users may update ONLY `read_at` on their own
--     notifications (row ownership enforced by RLS policy `notifications_mark_read`).
--   - Blocks non-admin edits to: id, user_id, channel, title, body, data_json,
--     sent_at, and created_at.
--   - Preserves legitimate admin (`public.is_admin()`) and server-side
--     (`service_role`, where `auth.uid() IS NULL`) operations.
--
-- Intentionally deferred (documented future prerequisites):
--   1. Phone-only SMS OTP signup: requires making `public.users.email` nullable
--      with CHECK (email IS NOT NULL OR phone IS NOT NULL) before enabling
--      email-less phone auth in Supabase Auth.
--   2. Financial ledger balanced double-entry enforcement: mandatory prerequisite
--      before live payment settlements — add `journal_batch_id UUID` + deferred
--      constraint trigger verifying SUM(debits) = SUM(credits) per batch, and
--      update payment/refund Edge Functions to emit offsetting pairs.
-- =============================================================================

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

DROP TRIGGER IF EXISTS trg_notifications_guard_update ON public.notifications;
CREATE TRIGGER trg_notifications_guard_update
  BEFORE UPDATE ON public.notifications
  FOR EACH ROW
  EXECUTE FUNCTION public.guard_notification_update_columns();

REVOKE ALL ON FUNCTION public.guard_notification_update_columns() FROM PUBLIC, anon, authenticated;

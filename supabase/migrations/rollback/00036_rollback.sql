-- =============================================================================
-- PLAZ Rollback 00036: Automated Webhook Recovery & Reconciliation (Batch F4)
-- Removes F4 RPCs, RLS policy, index, and retry/lease columns cleanly.
-- Preserves existing payment_webhook_events, gateway_settlement_batches,
-- reconciliation_exceptions, and audit_logs rows.
-- =============================================================================

BEGIN;

DROP FUNCTION IF EXISTS public.admin_requeue_webhook_event(UUID, TEXT);
DROP FUNCTION IF EXISTS public.reconcile_gateway_batch(TEXT, TEXT, DATE, DATE, JSONB);
DROP FUNCTION IF EXISTS public.complete_webhook_event_attempt(UUID, UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.claim_retryable_webhook_events(INTEGER, INTEGER);

DROP POLICY IF EXISTS webhook_events_finance_read ON public.payment_webhook_events;
REVOKE SELECT ON TABLE public.payment_webhook_events FROM authenticated;
DROP INDEX IF EXISTS public.idx_webhook_events_retry_queue;

ALTER TABLE public.payment_webhook_events DROP CONSTRAINT IF EXISTS payment_webhook_events_processing_status_check;
ALTER TABLE public.payment_webhook_events ADD CONSTRAINT payment_webhook_events_processing_status_check
  CHECK (processing_status IN ('received', 'processing', 'processed', 'ignored', 'failed', 'rejected_signature'));

ALTER TABLE public.payment_webhook_events
  DROP COLUMN IF EXISTS dead_lettered_at,
  DROP COLUMN IF EXISTS lease_token,
  DROP COLUMN IF EXISTS locked_until,
  DROP COLUMN IF EXISTS last_attempt_at,
  DROP COLUMN IF EXISTS next_retry_at,
  DROP COLUMN IF EXISTS max_attempts,
  DROP COLUMN IF EXISTS attempt_count;

DO $$
BEGIN
  IF to_regprocedure('public.claim_retryable_webhook_events(integer,integer)') IS NOT NULL
     OR to_regprocedure('public.reconcile_gateway_batch(text,text,date,date,jsonb)') IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00036 rollback]: Batch F4 RPCs still exist.';
  END IF;
  RAISE NOTICE 'PASS [00036 rollback]: Batch F4 objects removed cleanly.';
END;
$$;

COMMIT;

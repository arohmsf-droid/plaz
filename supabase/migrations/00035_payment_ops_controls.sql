-- =============================================================================
-- PLAZ Migration 00035: Payment Lifecycle & Operational Controls (Batch F3)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Adds two SECURITY DEFINER RPCs (search_path = public, pg_temp):
--   1. public.expire_stale_payment_attempts(p_order_id UUID DEFAULT NULL)
--   2. public.admin_resolve_reconciliation_exception(p_exception_id, p_status, p_resolution_notes)
--
-- Zero changes to accepted migrations 00028–00034.
-- Zero direct financial ledger edits, zero live gateway/refund/payout/wallet activation.
-- =============================================================================

BEGIN;

-- 1. Expire stale initiated payment attempts (never touches authorized/captured/refunded)
CREATE OR REPLACE FUNCTION public.expire_stale_payment_attempts(
  p_order_id UUID DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor      UUID := (SELECT auth.uid());
  v_is_service BOOLEAN := (v_actor IS NULL AND current_role = 'service_role')
                          OR COALESCE(current_setting('request.jwt.claim.role', TRUE), '') = 'service_role';
  v_expired_ids UUID[] := ARRAY[]::UUID[];
  v_row         RECORD;
  v_now         TIMESTAMPTZ := NOW();
BEGIN
  IF NOT v_is_service THEN
    IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role)) THEN
      RAISE EXCEPTION 'Only service_role, ops admins, or finance managers may expire stale payment attempts.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Lock eligible rows SKIP LOCKED so concurrent sweeps remain safe & non-blocking
  FOR v_row IN
    SELECT id, order_id, revision_id, amount_inr, expires_at
      FROM public.payments
     WHERE status = 'initiated'::public.payment_status
       AND expires_at IS NOT NULL
       AND expires_at <= v_now
       AND (p_order_id IS NULL OR order_id = p_order_id)
     ORDER BY created_at ASC
     FOR UPDATE SKIP LOCKED
  LOOP
    UPDATE public.payments
       SET status    = 'failed'::public.payment_status,
           failed_at = v_now,
           updated_at = v_now
     WHERE id = v_row.id
       AND status = 'initiated'::public.payment_status;

    IF FOUND THEN
      v_expired_ids := array_append(v_expired_ids, v_row.id);

      INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
      VALUES (
        v_actor,
        'PAYMENT_ATTEMPT_EXPIRED',
        'payments',
        v_row.id::TEXT,
        jsonb_build_object('status', 'initiated', 'expires_at', v_row.expires_at),
        jsonb_build_object('status', 'failed', 'failed_at', v_now, 'order_id', v_row.order_id, 'reason', 'ttl_expired')
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'expired_count', COALESCE(array_length(v_expired_ids, 1), 0),
    'expired_payment_ids', to_jsonb(v_expired_ids),
    'executed_at', v_now
  );
END;
$$;
REVOKE ALL ON FUNCTION public.expire_stale_payment_attempts(UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.expire_stale_payment_attempts(UUID) TO authenticated, service_role;

-- 2. Controlled reconciliation exception resolution RPC (strict transition allowlist)
CREATE OR REPLACE FUNCTION public.admin_resolve_reconciliation_exception(
  p_exception_id     UUID,
  p_status           TEXT,
  p_resolution_notes TEXT
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor   UUID := (SELECT auth.uid());
  v_notes   TEXT := btrim(COALESCE(p_resolution_notes, ''));
  v_exc     public.reconciliation_exceptions%ROWTYPE;
  v_allowed BOOLEAN := FALSE;
  v_now     TIMESTAMPTZ := NOW();
BEGIN
  IF v_actor IS NULL OR NOT (public.is_ops_admin() OR public.has_role('finance_manager'::public.plaz_role)) THEN
    RAISE EXCEPTION 'Only authorised ops admins or finance managers may resolve reconciliation exceptions.'
      USING ERRCODE = '42501';
  END IF;

  IF p_status NOT IN ('investigating', 'resolved', 'waived') THEN
    RAISE EXCEPTION 'Invalid target exception status: %.', p_status USING ERRCODE = '22023';
  END IF;

  IF length(v_notes) < 10 THEN
    RAISE EXCEPTION 'Resolution notes (min 10 characters) are mandatory.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_exc
    FROM public.reconciliation_exceptions
   WHERE id = p_exception_id
   FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reconciliation exception not found.' USING ERRCODE = 'P0002';
  END IF;

  -- Strict allowlist: open -> {investigating, resolved, waived}; investigating -> {resolved, waived}
  v_allowed := (
    (v_exc.status = 'open' AND p_status IN ('investigating', 'resolved', 'waived'))
    OR (v_exc.status = 'investigating' AND p_status IN ('resolved', 'waived'))
  );

  IF NOT v_allowed THEN
    RAISE EXCEPTION 'Invalid reconciliation exception transition: % -> %.', v_exc.status, p_status
      USING ERRCODE = '22023';
  END IF;

  UPDATE public.reconciliation_exceptions
     SET status           = p_status,
         resolution_notes = v_notes,
         resolved_by      = CASE WHEN p_status IN ('resolved', 'waived') THEN v_actor ELSE resolved_by END,
         resolved_at      = CASE WHEN p_status IN ('resolved', 'waived') THEN v_now ELSE resolved_at END
   WHERE id = p_exception_id;

  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    v_actor,
    'RECONCILIATION_EXCEPTION_UPDATED',
    'reconciliation_exceptions',
    p_exception_id::TEXT,
    jsonb_build_object('status', v_exc.status, 'exception_type', v_exc.exception_type),
    jsonb_build_object('status', p_status, 'resolution_notes', v_notes, 'resolved_at', CASE WHEN p_status IN ('resolved', 'waived') THEN v_now ELSE NULL END)
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'exception_id', p_exception_id,
    'from_status', v_exc.status,
    'to_status', p_status,
    'resolved_at', CASE WHEN p_status IN ('resolved', 'waived') THEN v_now ELSE NULL END
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_resolve_reconciliation_exception(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_resolve_reconciliation_exception(UUID, TEXT, TEXT) TO authenticated;

DO $$
BEGIN
  IF to_regprocedure('public.expire_stale_payment_attempts(uuid)') IS NULL
     OR to_regprocedure('public.admin_resolve_reconciliation_exception(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00035]: one or more Batch F3 RPCs missing.';
  END IF;
  RAISE NOTICE 'PASS [00035]: expire_stale_payment_attempts and admin_resolve_reconciliation_exception created.';
END;
$$;

COMMIT;

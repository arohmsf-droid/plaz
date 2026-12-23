-- =============================================================================
-- PLAZ Migration 00028: Atomic Product Approval RPC & State Consistency Guard
-- Proposed locally for review ONLY — NOT applied to Staging or Production.
--
-- Fixes the partial-update defect where updating only approval_status left
-- lifecycle_status = 'under_review', is_active = false, requires_rereview = true,
-- approved_by = NULL, approved_at = NULL.
--
-- Controls:
--   1. public.review_product(p_product_id, p_action, p_note)
--      - SECURITY DEFINER with locked search_path = public, pg_temp
--      - Enforces auth.uid() IS NOT NULL AND public.is_verification_staff()
--      - Locks target row FOR UPDATE
--      - Validates allowed actions: 'approve', 'reject', 'rereview'
--      - Requires p_note >= 5 chars for 'reject' and 'rereview'
--      - Atomically updates approval_status, lifecycle_status, is_active,
--        requires_rereview, approved_by, approved_at, material_change_note
--      - Writes immutable before/after audit record to public.audit_logs
--   2. Adds NOT VALID CHECK constraint chk_products_approved_state_consistency
--      so future inconsistent approved states are blocked without breaking any
--      existing Staging row pending authorised recovery via review_product().
--   3. Preserves seller self-approval protections in guard_product_privileged_columns().
--   4. Preserves customer visibility rule (approval_status='approved' AND is_active=true).
-- =============================================================================

BEGIN;

CREATE OR REPLACE FUNCTION public.review_product(
  p_product_id UUID,
  p_action     TEXT,
  p_note       TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor  UUID := (SELECT auth.uid());
  v_action TEXT := lower(btrim(COALESCE(p_action, '')));
  v_note   TEXT := NULLIF(btrim(COALESCE(p_note, '')), '');
  v_before public.products%ROWTYPE;
  v_after  public.products%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT public.is_verification_staff() THEN
    RAISE EXCEPTION 'Only authorised PLAZ verification reviewers or admins may review products.'
      USING ERRCODE = '42501';
  END IF;

  IF p_product_id IS NULL THEN
    RAISE EXCEPTION 'Product ID is required.'
      USING ERRCODE = '22004';
  END IF;

  IF v_action NOT IN ('approve', 'reject', 'rereview') THEN
    RAISE EXCEPTION 'Invalid product review action: %. Allowed: approve, reject, rereview.', COALESCE(p_action, '<null>')
      USING ERRCODE = '22023';
  END IF;

  IF v_action IN ('reject', 'rereview') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_before
    FROM public.products
   WHERE id = p_product_id
   FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Product not found.'
      USING ERRCODE = 'P0002';
  END IF;

  IF v_action = 'approve' THEN
    UPDATE public.products
       SET approval_status      = 'approved'::public.verification_status,
           lifecycle_status     = 'published'::public.product_lifecycle_status,
           is_active            = TRUE,
           requires_rereview    = FALSE,
           approved_by          = v_actor,
           approved_at          = NOW(),
           material_change_note = v_note
     WHERE id = p_product_id
    RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.products
       SET approval_status      = 'rejected'::public.verification_status,
           lifecycle_status     = 'rejected'::public.product_lifecycle_status,
           is_active            = FALSE,
           requires_rereview    = FALSE,
           approved_by          = NULL,
           approved_at          = NULL,
           material_change_note = v_note
     WHERE id = p_product_id
    RETURNING * INTO v_after;
  ELSE
    -- rereview / Needs Fix
    UPDATE public.products
       SET approval_status      = 'pending'::public.verification_status,
           lifecycle_status     = 'under_review'::public.product_lifecycle_status,
           is_active            = FALSE,
           requires_rereview    = TRUE,
           approved_by          = NULL,
           approved_at          = NULL,
           material_change_note = v_note
     WHERE id = p_product_id
    RETURNING * INTO v_after;
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id,
    action,
    entity_table,
    entity_id,
    before_state,
    after_state
  ) VALUES (
    v_actor,
    'PRODUCT_REVIEW_' || upper(v_action),
    'products',
    p_product_id::TEXT,
    jsonb_build_object(
      'approval_status',      v_before.approval_status,
      'lifecycle_status',     v_before.lifecycle_status,
      'is_active',            v_before.is_active,
      'requires_rereview',    v_before.requires_rereview,
      'approved_by',          v_before.approved_by,
      'approved_at',          v_before.approved_at,
      'material_change_note', v_before.material_change_note
    ),
    jsonb_build_object(
      'approval_status',      v_after.approval_status,
      'lifecycle_status',     v_after.lifecycle_status,
      'is_active',            v_after.is_active,
      'requires_rereview',    v_after.requires_rereview,
      'approved_by',          v_after.approved_by,
      'approved_at',          v_after.approved_at,
      'material_change_note', v_after.material_change_note
    )
  );

  RETURN jsonb_build_object(
    'ok',                   TRUE,
    'product_id',           v_after.id,
    'action',               v_action,
    'approval_status',      v_after.approval_status,
    'lifecycle_status',     v_after.lifecycle_status,
    'is_active',            v_after.is_active,
    'requires_rereview',    v_after.requires_rereview,
    'approved_by',          v_after.approved_by,
    'approved_at',          v_after.approved_at,
    'material_change_note', v_after.material_change_note
  );
END;
$$;

REVOKE ALL ON FUNCTION public.review_product(UUID, TEXT, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_product(UUID, TEXT, TEXT) TO authenticated;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'products'
       AND c.conname = 'chk_products_approved_state_consistency'
  ) THEN
    ALTER TABLE public.products
      ADD CONSTRAINT chk_products_approved_state_consistency CHECK (
        approval_status <> 'approved'::public.verification_status
        OR (
          lifecycle_status IN (
            'published'::public.product_lifecycle_status,
            'paused'::public.product_lifecycle_status
          )
          AND requires_rereview = FALSE
          AND approved_at IS NOT NULL
          AND approved_by IS NOT NULL
        )
      ) NOT VALID;
  END IF;
END;
$$;

DO $$
BEGIN
  IF to_regprocedure('public.review_product(uuid,text,text)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00028]: review_product RPC missing.';
  END IF;
  IF NOT EXISTS (
    SELECT 1
      FROM pg_constraint c
      JOIN pg_class t ON t.oid = c.conrelid
      JOIN pg_namespace n ON n.oid = t.relnamespace
     WHERE n.nspname = 'public'
       AND t.relname = 'products'
       AND c.conname = 'chk_products_approved_state_consistency'
  ) THEN
    RAISE EXCEPTION 'FAIL [00028]: chk_products_approved_state_consistency missing.';
  END IF;
  RAISE NOTICE 'PASS [00028]: atomic review_product RPC and NOT VALID approved-state consistency constraint created.';
END;
$$;

COMMIT;

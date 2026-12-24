-- =============================================================================
-- PLAZ Rollback 00044: Remove partner_documents, KYC gate & registration RPC
-- Restores F12.4 (00043) review_delivery_partner() without KYC document gate.
-- =============================================================================

BEGIN;

DROP POLICY IF EXISTS storage_partner_docs_upload ON storage.objects;
DROP FUNCTION IF EXISTS public.review_partner_document(UUID, TEXT, TEXT);
DROP FUNCTION IF EXISTS public.register_delivery_partner(TEXT, TEXT, TEXT, BOOLEAN, NUMERIC, TEXT, TEXT, TEXT, TEXT[], UUID);

DROP TRIGGER IF EXISTS trg_partner_documents_guard ON public.partner_documents;
DROP FUNCTION IF EXISTS public.guard_partner_document_columns();
DROP TABLE IF EXISTS public.partner_documents;

-- Restore 00043 review_delivery_partner()
CREATE OR REPLACE FUNCTION public.review_delivery_partner(
  p_partner_id  UUID,
  p_action      TEXT,
  p_note        TEXT DEFAULT NULL,
  p_home_hub_id UUID DEFAULT NULL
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
  v_before public.delivery_partners%ROWTYPE;
  v_after  public.delivery_partners%ROWTYPE;
BEGIN
  IF v_actor IS NULL OR NOT (public.is_platform_admin() OR public.is_ops_admin()) THEN
    RAISE EXCEPTION 'Only authorised PLAZ ops admins may review delivery partners.' USING ERRCODE = '42501';
  END IF;
  IF p_partner_id IS NULL THEN RAISE EXCEPTION 'Partner ID is required.' USING ERRCODE = '22004'; END IF;
  IF v_action NOT IN ('approve', 'reject', 'more_info', 'suspend', 'reactivate') THEN
    RAISE EXCEPTION 'Invalid partner review action: %.', COALESCE(p_action, '<null>') USING ERRCODE = '22023';
  END IF;
  IF v_action IN ('reject', 'more_info', 'suspend') AND length(COALESCE(v_note, '')) < 5 THEN
    RAISE EXCEPTION 'Review note (min 5 characters) is mandatory for %.', v_action USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_before FROM public.delivery_partners WHERE id = p_partner_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Delivery partner not found.' USING ERRCODE = 'P0002'; END IF;
  IF v_action IN ('approve', 'reactivate') THEN
    UPDATE public.delivery_partners
       SET status = 'active'::public.account_status, home_hub_id = COALESCE(p_home_hub_id, home_hub_id),
           approved_by = v_actor, approved_at = NOW(), review_note = v_note, updated_at = NOW()
     WHERE id = p_partner_id RETURNING * INTO v_after;
  ELSIF v_action = 'reject' THEN
    UPDATE public.delivery_partners
       SET status = 'rejected'::public.account_status, is_available = FALSE, approved_by = NULL, approved_at = NULL,
           review_note = v_note, updated_at = NOW()
     WHERE id = p_partner_id RETURNING * INTO v_after;
  ELSIF v_action = 'more_info' THEN
    UPDATE public.delivery_partners
       SET status = 'pending'::public.account_status, is_available = FALSE, review_note = v_note, updated_at = NOW()
     WHERE id = p_partner_id RETURNING * INTO v_after;
  ELSE
    UPDATE public.delivery_partners
       SET status = 'suspended'::public.account_status, is_available = FALSE, review_note = v_note, updated_at = NOW()
     WHERE id = p_partner_id RETURNING * INTO v_after;
  END IF;
  RETURN jsonb_build_object('ok', TRUE, 'partner_id', v_after.id, 'action', v_action, 'status', v_after.status,
    'is_available', v_after.is_available, 'home_hub_id', v_after.home_hub_id, 'review_note', v_after.review_note);
END;
$$;
REVOKE ALL ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.review_delivery_partner(UUID, TEXT, TEXT, UUID) TO authenticated;

DO $$
BEGIN
  RAISE NOTICE 'PASS [00044_rollback]: partner_documents removed and 00043 review_delivery_partner() restored.';
END;
$$;

COMMIT;

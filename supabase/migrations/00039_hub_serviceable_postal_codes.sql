-- =============================================================================
-- PLAZ Migration 00039: Hub PIN-Code Serviceability (Batch F11.6)
-- Local implementation for review ONLY — NOT applied to Staging or Production.
--
-- Adds normalized public.hub_serviceable_postal_codes mapping table, strict
-- RLS (ops_admin read-only; all mutations via audited SECURITY DEFINER RPC),
-- deterministic serviceable-hub lookup RPCs, and complete-route validation RPC.
-- Zero initial hub mappings inserted; existing 00001–00038 objects untouched.
-- =============================================================================

BEGIN;

CREATE TABLE IF NOT EXISTS public.hub_serviceable_postal_codes (
  id          UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  hub_id      UUID NOT NULL REFERENCES public.collection_hubs(id) ON DELETE RESTRICT,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^[0-9]{6}$'),
  is_active   BOOLEAN NOT NULL DEFAULT TRUE,
  created_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at  TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT uq_hub_serviceable_postal_code UNIQUE (hub_id, postal_code)
);

CREATE INDEX IF NOT EXISTS idx_hub_pin_lookup
  ON public.hub_serviceable_postal_codes (postal_code, is_active);

CREATE INDEX IF NOT EXISTS idx_hub_pin_hub
  ON public.hub_serviceable_postal_codes (hub_id, is_active);

-- Reuse project-standard updated_at trigger helper if present
DO $$
BEGIN
  IF to_regprocedure('public.set_updated_at()') IS NOT NULL THEN
    DROP TRIGGER IF EXISTS trg_hub_serviceable_postal_codes_updated_at
      ON public.hub_serviceable_postal_codes;
    CREATE TRIGGER trg_hub_serviceable_postal_codes_updated_at
      BEFORE UPDATE ON public.hub_serviceable_postal_codes
      FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();
  END IF;
END;
$$;

-- Strict least-privilege RLS: no anon access, no broad authenticated DML
ALTER TABLE public.hub_serviceable_postal_codes ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.hub_serviceable_postal_codes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.hub_serviceable_postal_codes TO authenticated;

DROP POLICY IF EXISTS hub_pin_ops_admin_read ON public.hub_serviceable_postal_codes;
CREATE POLICY hub_pin_ops_admin_read ON public.hub_serviceable_postal_codes
  FOR SELECT TO authenticated
  USING (public.is_ops_admin());

-- 1. Admin RPC: create or activate/deactivate a hub PIN mapping (never deletes history)
CREATE OR REPLACE FUNCTION public.admin_upsert_hub_postal_code(
  p_hub_id      UUID,
  p_postal_code TEXT,
  p_is_active   BOOLEAN DEFAULT TRUE,
  p_reason      TEXT DEFAULT NULL
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_actor    UUID := (SELECT auth.uid());
  v_pin      TEXT := btrim(COALESCE(p_postal_code, ''));
  v_reason   TEXT := NULLIF(btrim(COALESCE(p_reason, '')), '');
  v_hub      public.collection_hubs%ROWTYPE;
  v_existing public.hub_serviceable_postal_codes%ROWTYPE;
  v_row      public.hub_serviceable_postal_codes%ROWTYPE;
  v_action   TEXT;
BEGIN
  IF v_actor IS NULL OR NOT public.is_ops_admin() THEN
    RAISE EXCEPTION 'Only authorised ops admins may manage hub PIN serviceability.'
      USING ERRCODE = '42501';
  END IF;

  IF p_hub_id IS NULL THEN
    RAISE EXCEPTION 'Hub ID is required.' USING ERRCODE = '22004';
  END IF;

  IF v_pin !~ '^[0-9]{6}$' THEN
    RAISE EXCEPTION 'Invalid postal code "%". Must be exactly 6 digits.', v_pin
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_hub FROM public.collection_hubs WHERE id = p_hub_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Collection hub not found.' USING ERRCODE = 'P0002';
  END IF;

  SELECT * INTO v_existing
    FROM public.hub_serviceable_postal_codes
   WHERE hub_id = p_hub_id AND postal_code = v_pin
   FOR UPDATE;

  IF FOUND THEN
    UPDATE public.hub_serviceable_postal_codes
       SET is_active  = COALESCE(p_is_active, TRUE),
           updated_at = NOW()
     WHERE id = v_existing.id
     RETURNING * INTO v_row;
    v_action := CASE WHEN v_row.is_active THEN 'HUB_PIN_ACTIVATED' ELSE 'HUB_PIN_DEACTIVATED' END;
  ELSE
    INSERT INTO public.hub_serviceable_postal_codes (hub_id, postal_code, is_active)
    VALUES (p_hub_id, v_pin, COALESCE(p_is_active, TRUE))
    RETURNING * INTO v_row;
    v_action := 'HUB_PIN_ADDED';
  END IF;

  INSERT INTO public.audit_logs (
    actor_user_id, action, entity_table, entity_id, before_state, after_state
  ) VALUES (
    v_actor,
    v_action,
    'hub_serviceable_postal_codes',
    v_row.id::TEXT,
    CASE WHEN v_existing.id IS NULL THEN NULL ELSE jsonb_build_object(
      'hub_id', v_existing.hub_id,
      'hub_code', v_hub.code,
      'postal_code', v_existing.postal_code,
      'is_active', v_existing.is_active
    ) END,
    jsonb_build_object(
      'hub_id', v_row.hub_id,
      'hub_code', v_hub.code,
      'postal_code', v_row.postal_code,
      'is_active', v_row.is_active,
      'reason', v_reason
    )
  );

  RETURN jsonb_build_object(
    'ok', TRUE,
    'id', v_row.id,
    'hub_id', v_row.hub_id,
    'hub_code', v_hub.code,
    'postal_code', v_row.postal_code,
    'is_active', v_row.is_active,
    'action', v_action
  );
END;
$$;
REVOKE ALL ON FUNCTION public.admin_upsert_hub_postal_code(UUID, TEXT, BOOLEAN, TEXT) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.admin_upsert_hub_postal_code(UUID, TEXT, BOOLEAN, TEXT) TO authenticated, service_role;

-- 2. Deterministic lookup of active serviceable hubs for a PIN code
CREATE OR REPLACE FUNCTION public.get_serviceable_hubs(
  p_postal_code         TEXT,
  p_hub_type            public.hub_type DEFAULT NULL,
  p_requires_cold_chain BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_pin  TEXT := btrim(COALESCE(p_postal_code, ''));
  v_hubs JSONB;
BEGIN
  IF v_pin !~ '^[0-9]{6}$' THEN
    RETURN jsonb_build_object('ok', FALSE, 'reason', 'invalid_postal_code', 'hubs', '[]'::jsonb);
  END IF;

  SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_hubs
  FROM (
    SELECT jsonb_build_object(
      'hub_id', h.id,
      'code', h.code,
      'name', h.name,
      'hub_type', h.hub_type::TEXT,
      'city', h.city,
      'state', h.state,
      'has_cold_storage', h.has_cold_storage,
      'capacity_kg', h.capacity_kg
    ) AS row_obj
    FROM public.hub_serviceable_postal_codes m
    JOIN public.collection_hubs h ON h.id = m.hub_id
    WHERE m.postal_code = v_pin
      AND m.is_active = TRUE
      AND h.is_active = TRUE
      AND (p_hub_type IS NULL OR h.hub_type = p_hub_type)
      AND (NOT COALESCE(p_requires_cold_chain, FALSE) OR h.has_cold_storage = TRUE)
    ORDER BY h.hub_type::TEXT ASC, h.capacity_kg DESC, h.code ASC
  ) ranked;

  RETURN jsonb_build_object(
    'ok', TRUE,
    'postal_code', v_pin,
    'serviceable', jsonb_array_length(v_hubs) > 0,
    'count', jsonb_array_length(v_hubs),
    'hubs', v_hubs
  );
END;
$$;
REVOKE ALL ON FUNCTION public.get_serviceable_hubs(TEXT, public.hub_type, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_serviceable_hubs(TEXT, public.hub_type, BOOLEAN) TO authenticated, service_role;

-- 3. Complete route validation (seller pickup origin/hybrid + customer delivery destination/hybrid)
CREATE OR REPLACE FUNCTION public.check_pin_serviceability(
  p_seller_postal_code   TEXT,
  p_customer_postal_code TEXT,
  p_requires_cold_chain  BOOLEAN DEFAULT FALSE
)
RETURNS JSONB
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_seller_pin   TEXT := btrim(COALESCE(p_seller_postal_code, ''));
  v_customer_pin TEXT := btrim(COALESCE(p_customer_postal_code, ''));
  v_origins      JSONB;
  v_dests        JSONB;
BEGIN
  IF v_seller_pin !~ '^[0-9]{6}$' THEN
    RETURN jsonb_build_object('serviceable', FALSE, 'reason', 'invalid_seller_postal_code', 'origin_hubs', '[]'::jsonb, 'destination_hubs', '[]'::jsonb);
  END IF;
  IF v_customer_pin !~ '^[0-9]{6}$' THEN
    RETURN jsonb_build_object('serviceable', FALSE, 'reason', 'invalid_customer_postal_code', 'origin_hubs', '[]'::jsonb, 'destination_hubs', '[]'::jsonb);
  END IF;

  SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_origins
  FROM (
    SELECT jsonb_build_object(
      'hub_id', h.id, 'code', h.code, 'name', h.name, 'hub_type', h.hub_type::TEXT,
      'has_cold_storage', h.has_cold_storage, 'capacity_kg', h.capacity_kg
    ) AS row_obj
    FROM public.hub_serviceable_postal_codes m
    JOIN public.collection_hubs h ON h.id = m.hub_id
    WHERE m.postal_code = v_seller_pin
      AND m.is_active = TRUE
      AND h.is_active = TRUE
      AND h.hub_type IN ('origin'::public.hub_type, 'hybrid'::public.hub_type)
      AND (NOT COALESCE(p_requires_cold_chain, FALSE) OR h.has_cold_storage = TRUE)
    ORDER BY (h.hub_type = 'origin'::public.hub_type) DESC, h.capacity_kg DESC, h.code ASC
  ) o;

  SELECT COALESCE(jsonb_agg(row_obj), '[]'::jsonb) INTO v_dests
  FROM (
    SELECT jsonb_build_object(
      'hub_id', h.id, 'code', h.code, 'name', h.name, 'hub_type', h.hub_type::TEXT,
      'has_cold_storage', h.has_cold_storage, 'capacity_kg', h.capacity_kg
    ) AS row_obj
    FROM public.hub_serviceable_postal_codes m
    JOIN public.collection_hubs h ON h.id = m.hub_id
    WHERE m.postal_code = v_customer_pin
      AND m.is_active = TRUE
      AND h.is_active = TRUE
      AND h.hub_type IN ('destination'::public.hub_type, 'hybrid'::public.hub_type)
      AND (NOT COALESCE(p_requires_cold_chain, FALSE) OR h.has_cold_storage = TRUE)
    ORDER BY (h.hub_type = 'destination'::public.hub_type) DESC, h.capacity_kg DESC, h.code ASC
  ) d;

  IF jsonb_array_length(v_origins) = 0 THEN
    RETURN jsonb_build_object(
      'serviceable', FALSE,
      'reason', 'seller_pickup_not_serviceable',
      'origin_hubs', '[]'::jsonb,
      'destination_hubs', v_dests
    );
  END IF;

  IF jsonb_array_length(v_dests) = 0 THEN
    RETURN jsonb_build_object(
      'serviceable', FALSE,
      'reason', 'customer_delivery_not_serviceable',
      'origin_hubs', v_origins,
      'destination_hubs', '[]'::jsonb
    );
  END IF;

  RETURN jsonb_build_object(
    'serviceable', TRUE,
    'reason', NULL,
    'selected_origin_hub', v_origins->0,
    'selected_destination_hub', v_dests->0,
    'origin_hubs', v_origins,
    'destination_hubs', v_dests
  );
END;
$$;
REVOKE ALL ON FUNCTION public.check_pin_serviceability(TEXT, TEXT, BOOLEAN) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.check_pin_serviceability(TEXT, TEXT, BOOLEAN) TO authenticated, service_role;

DO $$
BEGIN
  IF to_regclass('public.hub_serviceable_postal_codes') IS NULL
     OR to_regprocedure('public.admin_upsert_hub_postal_code(uuid,text,boolean,text)') IS NULL
     OR to_regprocedure('public.get_serviceable_hubs(text,public.hub_type,boolean)') IS NULL
     OR to_regprocedure('public.check_pin_serviceability(text,text,boolean)') IS NULL THEN
    RAISE EXCEPTION 'FAIL [00039]: one or more hub serviceability objects missing.';
  END IF;
  RAISE NOTICE 'PASS [00039]: hub_serviceable_postal_codes table, RLS, and 3 serviceability RPCs created.';
END;
$$;

COMMIT;

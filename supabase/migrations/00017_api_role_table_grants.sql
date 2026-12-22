-- =============================================================================
-- PLAZ Migration 00017: Least-Privilege Table & Column API Role Grants
-- Version: 00017 (additive — zero edits to migrations 00001-00016)
-- Status:  DRAFT FOR STATIC REVIEW — DO NOT EXECUTE WITHOUT EXPLICIT APPROVAL
--
-- Root Cause Addressed:
--   On PLAZ Staging (dtnjmavceiuetxethepu), `pg_default_acl` for role
--   `postgres` in schema `public` omits `arwd` (SELECT, INSERT, UPDATE, DELETE)
--   for `anon`, `authenticated`, and `service_role`, leaving only `Dxtm`
--   (TRUNCATE, REFERENCES, TRIGGER, MAINTAIN). PostgREST therefore returns
--   HTTP 403 (PostgreSQL 42501) on all 66 PLAZ application tables.
--
-- Key Security Guarantees:
--   1. Explicit list of all 66 PLAZ tables (never wildcard ALL TABLES).
--   2. Explicitly EXCLUDES `public.spatial_ref_sys` and PostGIS views
--      (`geography_columns`, `geometry_columns`), owned by `supabase_admin`.
--   3. Revokes `ALL PRIVILEGES` (including TRUNCATE, REFERENCES, TRIGGER,
--      MAINTAIN) from `PUBLIC, anon, authenticated, service_role` on all 66 tables.
--   4. `service_role` receives minimum required DML only:
--        - 2 immutable tables (`audit_logs`, `financial_ledger_entries`): S, I
--        - 6 no-delete evidence tables:                                   S, I, U
--        - 58 remaining application tables:                               S, I, U, D
--   5. `authenticated` receives table-by-table DML matching existing RLS:
--        - 24 tables: S, I, U, D
--        - 20 tables: S, I, U
--        -  3 tables: S, U
--        -  3 tables: S, I
--        - 15 tables: S only
--        -  1 table (`idempotency_keys`): NONE (pure server/Edge-Function table)
--      Total = 66 tables.
--   6. `anon` receives STRICT COLUMN-LEVEL `SELECT` ONLY on 15 public tables
--      (zero table-level `SELECT`, zero write privileges, zero exposure of
--      contact/KYC/payout/IFSC/address/traceability/approval/user-ID/evidence
--      columns). Raw `customer_disclosures` remains completely inaccessible to
--      `anon` (public reads go through `get_public_customer_disclosures` RPC).
--   7. Adds two `security_invoker = true` public views:
--        - `public.public_seller_profiles`
--        - `public.public_collection_hubs`
--      (No SECURITY DEFINER view advisor warnings; backed by column grants.)
--   8. Tightens `public.knowledge_articles` RLS policy `knowledge_read` so
--      `audience_roles` is enforced:
--        - `anon` / unauthenticated: published, non-confidential, AND
--          `'customer'` explicitly in `audience_roles`.
--        - `authenticated`: published, non-confidential, AND caller holds at
--          least one role in `audience_roles`.
--        - `is_admin()`: full administrative visibility.
--      Also verifies `public.offer_pack_variants` policy `offer_variants_read`
--      (already replaced in 00013 from 00012's `USING (TRUE)`) stays properly
--      restricted and that zero `USING (true)` policies exist in `public`.
--      All other RLS policies, triggers, and SECURITY DEFINER EXECUTE grants
--      remain completely unchanged.
--   9. Note on `public.logistics_rate_rules`: RLS policy `logistics_rules_read`
--      currently allows any `authenticated` user to read commercial pricing
--      ratios (`plaz_subsidy_ratio`, `seller_share_ratio`). Because customers,
--      sellers, and admins share the Postgres role `authenticated`, table
--      grants alone cannot separate them. Recommended follow-up migration
--      `00018`: restrict `logistics_rules_read` to `is_admin()` only and
--      expose a `SECURITY DEFINER` `calculate_delivery_quote(...)` RPC for
--      customer/seller quotes.
--  10. Production Warning: Do NOT assume Production matches Staging ACLs.
--      Capture Production's actual `pg_default_acl` and per-table ACLs before
--      applying or rolling back on Production.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. Reset ALL table-level privileges on the 66 explicit PLAZ application tables
--    (Excludes public.spatial_ref_sys, geography_columns, geometry_columns!)
-- -----------------------------------------------------------------------------
REVOKE ALL PRIVILEGES ON TABLE
  public.ai_decision_logs,
  public.audit_logs,
  public.awarded_verification_badges,
  public.background_jobs,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.complaints,
  public.customer_addresses,
  public.customer_disclosures,
  public.customers,
  public.delivery_assignments,
  public.delivery_partners,
  public.financial_ledger_entries,
  public.hub_inventory,
  public.idempotency_keys,
  public.inventory,
  public.knowledge_acknowledgements,
  public.knowledge_articles,
  public.lab_reports,
  public.legacy_storage_inventory,
  public.logistics_rate_rules,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.notifications,
  public.offer_capacity_reservations,
  public.offer_events,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.order_evidence,
  public.order_fulfilment_groups,
  public.order_items,
  public.orders,
  public.payments,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.product_tag_definitions,
  public.product_tag_events,
  public.products,
  public.quality_inspections,
  public.recall_affected_items,
  public.refunds,
  public.replacement_offers,
  public.reviews,
  public.seller_acceptance_reminders,
  public.seller_agreements,
  public.seller_commissions,
  public.seller_documents,
  public.seller_facilities,
  public.seller_media,
  public.seller_product_offers,
  public.seller_settlements,
  public.seller_verifications,
  public.sellers,
  public.subscription_orders,
  public.subscription_plans,
  public.subscriptions,
  public.system_settings,
  public.user_roles,
  public.users,
  public.verification_badges
FROM PUBLIC, anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 2. service_role: Minimum required DML only (NO TRUNCATE/REFERENCES/TRIGGER/MAINTAIN)
--    Total = 2 + 6 + 58 = 66 tables
-- -----------------------------------------------------------------------------
-- 2a. Immutable append-only tables (2 tables — prevent_immutable_mutation())
GRANT SELECT, INSERT ON TABLE
  public.audit_logs,
  public.financial_ledger_entries
TO service_role;

-- 2b. Protected evidence tables (6 tables — prevent_evidence_hard_delete())
GRANT SELECT, INSERT, UPDATE ON TABLE
  public.customer_disclosures,
  public.lab_reports,
  public.order_evidence,
  public.quality_inspections,
  public.seller_documents,
  public.seller_media
TO service_role;

-- 2c. Standard application tables (58 tables)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.ai_decision_logs,
  public.awarded_verification_badges,
  public.background_jobs,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.complaints,
  public.customer_addresses,
  public.customers,
  public.delivery_assignments,
  public.delivery_partners,
  public.hub_inventory,
  public.idempotency_keys,
  public.inventory,
  public.knowledge_acknowledgements,
  public.knowledge_articles,
  public.legacy_storage_inventory,
  public.logistics_rate_rules,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.notifications,
  public.offer_capacity_reservations,
  public.offer_events,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.order_fulfilment_groups,
  public.order_items,
  public.orders,
  public.payments,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.product_tag_definitions,
  public.product_tag_events,
  public.products,
  public.recall_affected_items,
  public.refunds,
  public.replacement_offers,
  public.reviews,
  public.seller_acceptance_reminders,
  public.seller_agreements,
  public.seller_commissions,
  public.seller_facilities,
  public.seller_product_offers,
  public.seller_settlements,
  public.seller_verifications,
  public.sellers,
  public.subscription_orders,
  public.subscription_plans,
  public.subscriptions,
  public.system_settings,
  public.user_roles,
  public.users,
  public.verification_badges
TO service_role;

-- -----------------------------------------------------------------------------
-- 3. authenticated: Table-by-table DML matching existing RLS policies
--    Total = 24 + 20 + 3 + 3 + 15 + 1 (none) = 66 tables
-- -----------------------------------------------------------------------------
-- 3a. SELECT, INSERT, UPDATE, DELETE (24 tables — RLS-gated user/seller/admin CRUD)
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE
  public.awarded_verification_badges,
  public.cart_items,
  public.carts,
  public.collection_hubs,
  public.customer_addresses,
  public.hub_inventory,
  public.inventory,
  public.knowledge_articles,
  public.logistics_rate_rules,
  public.offer_pack_variants,
  public.offer_recurring_schedules,
  public.platform_fees,
  public.product_active_tags,
  public.product_batches,
  public.product_categories,
  public.product_tag_definitions,
  public.seller_commissions,
  public.seller_facilities,
  public.seller_product_offers,
  public.seller_verifications,
  public.subscription_plans,
  public.system_settings,
  public.user_roles,
  public.verification_badges
TO authenticated;

-- 3b. SELECT, INSERT, UPDATE (20 tables — NO DELETE; soft-archive/lifecycle-managed)
GRANT SELECT, INSERT, UPDATE ON TABLE
  public.complaints,
  public.customer_disclosures,
  public.customers,
  public.delivery_partners,
  public.knowledge_acknowledgements,
  public.lab_reports,
  public.logistics_shipments,
  public.maker_checker_approvals,
  public.order_fulfilment_groups,
  public.orders,
  public.product_images,
  public.product_recalls,
  public.product_tag_applications,
  public.products,
  public.quality_inspections,
  public.recall_affected_items,
  public.seller_documents,
  public.seller_media,
  public.seller_settlements,
  public.sellers
TO authenticated;

-- 3c. SELECT, UPDATE (3 tables — rows created server-side or by auth trigger)
GRANT SELECT, UPDATE ON TABLE
  public.delivery_assignments,
  public.notifications,
  public.users
TO authenticated;

-- 3d. SELECT, INSERT (3 tables — append-only submissions)
GRANT SELECT, INSERT ON TABLE
  public.order_evidence,
  public.reviews,
  public.seller_agreements
TO authenticated;

-- 3e. SELECT only (15 tables — immutable, server-written, or audit/internal read)
--     Note: `public.idempotency_keys` receives NO grants for `authenticated`
--     (zero browser/UI reads; accessed exclusively via `service_role` / RPCs).
GRANT SELECT ON TABLE
  public.ai_decision_logs,
  public.audit_logs,
  public.background_jobs,
  public.financial_ledger_entries,
  public.legacy_storage_inventory,
  public.offer_capacity_reservations,
  public.offer_events,
  public.order_items,
  public.payments,
  public.product_tag_events,
  public.refunds,
  public.replacement_offers,
  public.seller_acceptance_reminders,
  public.subscription_orders,
  public.subscriptions
TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. anon: STRICT COLUMN-LEVEL SELECT ONLY on 15 genuinely public tables
--    - ZERO table-level SELECT grants to anon (prevents SELECT * from leaking
--      internal/PII/commercial/evidence columns).
--    - ZERO write/extra grants to anon anywhere.
--    - Existing RLS policies continue to filter rows to active/approved/visible.
--    - Raw `customer_disclosures` remains inaccessible to anon.
-- -----------------------------------------------------------------------------

-- 4.1 awarded_verification_badges (7 safe cols; excludes inspection/lab/doc IDs, awarded_by, revoked_reason)
GRANT SELECT (
  id, badge_id, seller_id, product_id, status, awarded_at, expires_at
) ON public.awarded_verification_badges TO anon;

-- 4.2 collection_hubs (9 safe cols; excludes address_line_1/2, postal_code, location, capacity_kg, contact_phone, timestamps)
GRANT SELECT (
  id, code, name, hub_type, city, state, has_cold_storage, operating_hours_json, is_active
) ON public.collection_hubs TO anon;

-- 4.3 knowledge_articles (12 safe cols; excludes audience_roles, is_confidential_internal, requires_acknowledgement, owner_user_id, approved_by, review_due_at, created_at)
GRANT SELECT (
  id, slug, title, summary, body_markdown, content_type,
  category_slug, language, version, status, effective_from, updated_at
) ON public.knowledge_articles TO anon;

-- 4.4 offer_pack_variants (9 safe cols; excludes created_at)
GRANT SELECT (
  id, offer_id, label, pack_size_base, price_inr,
  min_order_qty, max_order_qty, is_custom_pack, is_active
) ON public.offer_pack_variants TO anon;

-- 4.5 product_active_tags (6 safe cols; excludes application_id, evidence_ref_summary, assigned_by)
GRANT SELECT (
  id, product_id, tag_tier, assigned_at, expires_at, is_active
) ON public.product_active_tags TO anon;

-- 4.6 product_categories (10 safe cols; excludes created_at, updated_at)
GRANT SELECT (
  id, parent_id, name, slug, description, image_url,
  requires_cold_chain, requires_fssai, is_active, sort_order
) ON public.product_categories TO anon;

-- 4.7 product_images (13 safe cols; excludes staging_bucket/path, mime/size, sha256_checksum, scan/review status, uploaded_by, reviewed_by/at, rejection_reason, version, replaces_image_id, archived_at, created_at)
GRANT SELECT (
  id, product_id, storage_path, alt_text, is_primary, sort_order,
  published_bucket, published_path, thumbnail_path, image_role,
  width_px, height_px, published_at
) ON public.product_images TO anon;

-- 4.8 product_tag_definitions (9 safe cols; excludes updated_at)
GRANT SELECT (
  id, tag_tier, display_name, scope_explanation, criteria_json,
  requires_independent_evidence, does_not_imply_govt_endorsement,
  validity_days, is_active
) ON public.product_tag_definitions TO anon;

-- 4.9 products (32 safe cols; excludes supplier_traceability_notes, approved_by, approved_at, requires_rereview, material_change_note, dimensions, lifecycle_status, timestamps)
GRANT SELECT (
  id, seller_id, category_id, sku, name, slug, short_description, description,
  unit_label, net_weight_kg, base_price_inr, mrp_inr, tax_rate_percent,
  shelf_life_days, requires_cold_chain, is_subscription_eligible,
  is_preorder_eligible, is_batch_order_eligible, origin_region,
  has_verified_organic_evidence, approval_status, is_active,
  ingredients, allergens, nutrition_json, storage_instructions,
  base_unit, pack_mode, allow_custom_pack, custom_pack_min_qty,
  custom_pack_max_qty, custom_pack_step
) ON public.products TO anon;

-- 4.10 reviews (9 safe cols; excludes order_item_id, customer_id, updated_at)
GRANT SELECT (
  id, product_id, seller_id, rating, title, comment,
  is_verified_purchase, is_visible, created_at
) ON public.reviews TO anon;

-- 4.11 seller_product_offers (18 safe cols; excludes schedule_id, origin_hub_id, reserved/confirmed/cancelled_capacity_base, continuation_prompt_status, timestamps)
GRANT SELECT (
  id, seller_id, product_id, fulfilment_date, production_window, timezone,
  order_opens_at, customer_order_deadline, seller_acceptance_deadline,
  base_unit, total_capacity_base, pack_mode, handover_method,
  service_postal_codes, lead_time_hours, cancellation_policy,
  customer_notes, status
) ON public.seller_product_offers TO anon;

-- 4.12 sellers (9 safe cols ONLY; excludes user_id, legal_entity_name, fssai_license_number/expires_at, gstin, business_phone/email, address_line_1/2, postal_code, location, payout_account_last4, payout_ifsc, payout_verified, approved_by/at, lifecycle_status, reliability_score, avg_acceptance_minutes, timestamps)
GRANT SELECT (
  id, business_name, slug, description, status, city, state,
  is_custom_pack_friendly, operating_hours_json
) ON public.sellers TO anon;

-- 4.13 subscription_plans (8 safe cols; excludes created_at, updated_at)
GRANT SELECT (
  id, code, name, audience, billing_interval, price_inr, benefits_json, is_active
) ON public.subscription_plans TO anon;

-- 4.14 system_settings (4 safe cols; excludes updated_by, updated_at)
GRANT SELECT (
  key, value_json, description, is_public
) ON public.system_settings TO anon;

-- 4.15 verification_badges (8 safe cols; excludes requires_regulatory_document/lab_report/facility_inspection, timestamps)
GRANT SELECT (
  id, code, name, category, description, icon_name, validity_days, is_active
) ON public.verification_badges TO anon;

-- -----------------------------------------------------------------------------
-- 5. Safe Public Views (security_invoker = true — zero SECURITY DEFINER risk)
--    Allows frontend `.select('*')` without touching sensitive base columns.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE VIEW public.public_seller_profiles
WITH (security_invoker = true) AS
SELECT
  id,
  business_name,
  slug,
  description,
  status,
  city,
  state,
  is_custom_pack_friendly,
  operating_hours_json
FROM public.sellers
WHERE status = 'active';

REVOKE ALL PRIVILEGES ON TABLE public.public_seller_profiles FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_seller_profiles TO anon, authenticated, service_role;

CREATE OR REPLACE VIEW public.public_collection_hubs
WITH (security_invoker = true) AS
SELECT
  id,
  code,
  name,
  hub_type,
  city,
  state,
  has_cold_storage,
  operating_hours_json,
  is_active
FROM public.collection_hubs
WHERE is_active = TRUE;

REVOKE ALL PRIVILEGES ON TABLE public.public_collection_hubs FROM PUBLIC, anon, authenticated, service_role;
GRANT SELECT ON TABLE public.public_collection_hubs TO anon, authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 5b. RLS Policy Hardening: Enforce `audience_roles` on `knowledge_articles`
--     (00012's `knowledge_read` omitted `audience_roles`, exposing seller/partner/
--     staff articles to anon and customers.)
--     Also idempotently ensures `offer_variants_read` matches 00013 (replacing
--     00012's historical `USING (TRUE)` definition — verified in section 6l).
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS knowledge_read ON public.knowledge_articles;
CREATE POLICY knowledge_read ON public.knowledge_articles
  FOR SELECT USING (
    public.is_admin()
    OR (
      status = 'published'
      AND is_confidential_internal = FALSE
      AND (
        (auth.uid() IS NULL AND 'customer'::public.plaz_role = ANY(audience_roles))
        OR (
          auth.uid() IS NOT NULL
          AND EXISTS (
            SELECT 1
              FROM public.user_roles ur
             WHERE ur.user_id = auth.uid()
               AND ur.role = ANY(audience_roles)
          )
        )
      )
    )
  );

DROP POLICY IF EXISTS offer_variants_read ON public.offer_pack_variants;
CREATE POLICY offer_variants_read ON public.offer_pack_variants
  FOR SELECT USING (
    EXISTS (
      SELECT 1
        FROM public.seller_product_offers o
       WHERE o.id = offer_id
         AND (
           o.status IN ('open', 'sold_out', 'scheduled')
           OR o.seller_id = public.current_seller_id()
           OR public.is_admin()
         )
    )
  );

-- -----------------------------------------------------------------------------
-- 6. Strengthened Post-Grant Self-Verification (aborts transaction on drift)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_rec           RECORD;
  v_total_tables  INT;
  v_rls_enabled   INT;
  v_is_pg17       BOOLEAN := current_setting('server_version_num')::INT >= 170000;
  v_actual_sr     TEXT;
  v_actual_auth   TEXT;
  v_actual_cols   TEXT[];
  v_missing_cols  TEXT[];
  v_extra_cols    TEXT[];
  v_bad_col       RECORD;
  v_public_grants INT;
  v_extra_privs   INT;
  v_view_count    INT;
  v_bad_col_acl   INT;
  v_anon_nonpub   INT;
  v_seq_grants    INT;
  v_bad_inherit   INT;
  v_view_bad      INT;
  v_using_true    INT;
  v_kr_count      INT;
  v_kr_row        RECORD;
  v_kr_norm       TEXT;
  v_ov_count      INT;
  v_ov_row        RECORD;
  v_ov_norm       TEXT;
  v_kr_expected   TEXT[];
  v_ov_expected   TEXT[];
  v_srs_owner     TEXT;
  v_srs_select    BOOLEAN;
BEGIN
  -- 6a. Exact 66 PLAZ tables with RLS enabled
  SELECT COUNT(*), COUNT(*) FILTER (WHERE c.relrowsecurity)
    INTO v_total_tables, v_rls_enabled
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys';

  IF v_total_tables <> 66 OR v_rls_enabled <> 66 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected 66 PLAZ tables with RLS enabled (got total=%, rls=%).', v_total_tables, v_rls_enabled;
  END IF;

  -- 6b. Verify EXACT privilege signature per table + EXACT anon column allowlist for all 66 tables
  FOR v_rec IN
    SELECT * FROM (VALUES
      -- (table_name, expected_sr_dml, expected_auth_dml, expected_anon_select_columns)
      ('ai_decision_logs',            'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('audit_logs',                  'SI',   'S',    ARRAY[]::TEXT[]),
      ('awarded_verification_badges', 'SIUD', 'SIUD', ARRAY['awarded_at','badge_id','expires_at','id','product_id','seller_id','status']),
      ('background_jobs',             'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('cart_items',                  'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('carts',                       'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('collection_hubs',             'SIUD', 'SIUD', ARRAY['city','code','has_cold_storage','hub_type','id','is_active','name','operating_hours_json','state']),
      ('complaints',                  'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('customer_addresses',          'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('customer_disclosures',        'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('customers',                   'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('delivery_assignments',        'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('delivery_partners',           'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('financial_ledger_entries',    'SI',   'S',    ARRAY[]::TEXT[]),
      ('hub_inventory',               'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('idempotency_keys',            'SIUD', '',     ARRAY[]::TEXT[]),
      ('inventory',                   'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('knowledge_acknowledgements',  'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('knowledge_articles',          'SIUD', 'SIUD', ARRAY['body_markdown','category_slug','content_type','effective_from','id','language','slug','status','summary','title','updated_at','version']),
      ('lab_reports',                 'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('legacy_storage_inventory',    'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('logistics_rate_rules',        'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('logistics_shipments',         'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('maker_checker_approvals',     'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('notifications',               'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('offer_capacity_reservations', 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('offer_events',                'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('offer_pack_variants',         'SIUD', 'SIUD', ARRAY['id','is_active','is_custom_pack','label','max_order_qty','min_order_qty','offer_id','pack_size_base','price_inr']),
      ('offer_recurring_schedules',   'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('order_evidence',              'SIU',  'SI',   ARRAY[]::TEXT[]),
      ('order_fulfilment_groups',     'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('order_items',                 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('orders',                      'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('payments',                    'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('platform_fees',               'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('product_active_tags',         'SIUD', 'SIUD', ARRAY['assigned_at','expires_at','id','is_active','product_id','tag_tier']),
      ('product_batches',             'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('product_categories',          'SIUD', 'SIUD', ARRAY['description','id','image_url','is_active','name','parent_id','requires_cold_chain','requires_fssai','slug','sort_order']),
      ('product_images',              'SIUD', 'SIU',  ARRAY['alt_text','height_px','id','image_role','is_primary','product_id','published_at','published_bucket','published_path','sort_order','storage_path','thumbnail_path','width_px']),
      ('product_recalls',             'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('product_tag_applications',    'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('product_tag_definitions',     'SIUD', 'SIUD', ARRAY['criteria_json','display_name','does_not_imply_govt_endorsement','id','is_active','requires_independent_evidence','scope_explanation','tag_tier','validity_days']),
      ('product_tag_events',          'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('products',                    'SIUD', 'SIU',  ARRAY['allergens','allow_custom_pack','approval_status','base_price_inr','base_unit','category_id','custom_pack_max_qty','custom_pack_min_qty','custom_pack_step','description','has_verified_organic_evidence','id','ingredients','is_active','is_batch_order_eligible','is_preorder_eligible','is_subscription_eligible','mrp_inr','name','net_weight_kg','nutrition_json','origin_region','pack_mode','requires_cold_chain','seller_id','shelf_life_days','short_description','sku','slug','storage_instructions','tax_rate_percent','unit_label']),
      ('quality_inspections',         'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('recall_affected_items',       'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('refunds',                     'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('replacement_offers',          'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('reviews',                     'SIUD', 'SI',   ARRAY['comment','created_at','id','is_verified_purchase','is_visible','product_id','rating','seller_id','title']),
      ('seller_acceptance_reminders', 'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('seller_agreements',           'SIUD', 'SI',   ARRAY[]::TEXT[]),
      ('seller_commissions',          'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('seller_documents',            'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('seller_facilities',           'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('seller_media',                'SIU',  'SIU',  ARRAY[]::TEXT[]),
      ('seller_product_offers',       'SIUD', 'SIUD', ARRAY['base_unit','cancellation_policy','customer_notes','customer_order_deadline','fulfilment_date','handover_method','id','lead_time_hours','order_opens_at','pack_mode','product_id','production_window','seller_acceptance_deadline','seller_id','service_postal_codes','status','timezone','total_capacity_base']),
      ('seller_settlements',          'SIUD', 'SIU',  ARRAY[]::TEXT[]),
      ('seller_verifications',        'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('sellers',                     'SIUD', 'SIU',  ARRAY['business_name','city','description','id','is_custom_pack_friendly','operating_hours_json','slug','state','status']),
      ('subscription_orders',         'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('subscription_plans',          'SIUD', 'SIUD', ARRAY['audience','benefits_json','billing_interval','code','id','is_active','name','price_inr']),
      ('subscriptions',               'SIUD', 'S',    ARRAY[]::TEXT[]),
      ('system_settings',             'SIUD', 'SIUD', ARRAY['description','is_public','key','value_json']),
      ('user_roles',                  'SIUD', 'SIUD', ARRAY[]::TEXT[]),
      ('users',                       'SIUD', 'SU',   ARRAY[]::TEXT[]),
      ('verification_badges',         'SIUD', 'SIUD', ARRAY['category','code','description','icon_name','id','is_active','name','validity_days'])
    ) AS t(tbl, exp_sr, exp_auth, exp_anon_cols)
  LOOP
    SELECT
      (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'SELECT') THEN 'S' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'INSERT') THEN 'I' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'UPDATE') THEN 'U' ELSE '' END)
      || (CASE WHEN has_table_privilege('service_role', format('public.%I', v_rec.tbl), 'DELETE') THEN 'D' ELSE '' END),
      (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'SELECT') THEN 'S' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'INSERT') THEN 'I' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'UPDATE') THEN 'U' ELSE '' END)
      || (CASE WHEN has_table_privilege('authenticated', format('public.%I', v_rec.tbl), 'DELETE') THEN 'D' ELSE '' END),
      COALESCE(
        (SELECT array_agg(a.attname::TEXT ORDER BY a.attname)
           FROM pg_attribute a
           JOIN pg_class c ON c.oid = a.attrelid
           JOIN pg_namespace n ON n.oid = c.relnamespace
          WHERE n.nspname = 'public' AND c.relname = v_rec.tbl
            AND a.attnum > 0 AND NOT a.attisdropped
            AND has_column_privilege('anon', c.oid, a.attnum, 'SELECT')),
        ARRAY[]::TEXT[]
      )
    INTO v_actual_sr, v_actual_auth, v_actual_cols;

    IF v_actual_sr <> v_rec.exp_sr THEN
      RAISE EXCEPTION 'FAIL [00017]: service_role priv mismatch on % (expected=%, got=%).', v_rec.tbl, v_rec.exp_sr, v_actual_sr;
    END IF;
    IF v_actual_auth <> v_rec.exp_auth THEN
      RAISE EXCEPTION 'FAIL [00017]: authenticated priv mismatch on % (expected=%, got=%).', v_rec.tbl, v_rec.exp_auth, v_actual_auth;
    END IF;
    IF has_table_privilege('anon', format('public.%I', v_rec.tbl), 'SELECT') THEN
      RAISE EXCEPTION 'FAIL [00017]: anon must NOT hold table-level SELECT on % (use column-level grants only).', v_rec.tbl;
    END IF;

    SELECT COALESCE(array_agg(c ORDER BY c), ARRAY[]::TEXT[])
      INTO v_missing_cols
      FROM unnest(v_rec.exp_anon_cols) AS c
     WHERE NOT (c = ANY(v_actual_cols));

    SELECT COALESCE(array_agg(c ORDER BY c), ARRAY[]::TEXT[])
      INTO v_extra_cols
      FROM unnest(v_actual_cols) AS c
     WHERE NOT (c = ANY(v_rec.exp_anon_cols));

    IF array_length(v_missing_cols, 1) IS NOT NULL OR array_length(v_extra_cols, 1) IS NOT NULL THEN
      RAISE EXCEPTION 'FAIL [00017]: anon column allowlist mismatch on % (missing=%, extra=%).', v_rec.tbl, v_missing_cols, v_extra_cols;
    END IF;
  END LOOP;

  -- 6c. Explicitly confirm sensitive columns are NOT readable by anon
  FOR v_bad_col IN
    SELECT * FROM (VALUES
      ('sellers', 'user_id'),
      ('sellers', 'legal_entity_name'),
      ('sellers', 'fssai_license_number'),
      ('sellers', 'fssai_expires_at'),
      ('sellers', 'gstin'),
      ('sellers', 'business_phone'),
      ('sellers', 'business_email'),
      ('sellers', 'address_line_1'),
      ('sellers', 'address_line_2'),
      ('sellers', 'postal_code'),
      ('sellers', 'location'),
      ('sellers', 'payout_account_last4'),
      ('sellers', 'payout_ifsc'),
      ('sellers', 'payout_verified'),
      ('sellers', 'approved_by'),
      ('collection_hubs', 'contact_phone'),
      ('collection_hubs', 'address_line_1'),
      ('collection_hubs', 'address_line_2'),
      ('collection_hubs', 'postal_code'),
      ('collection_hubs', 'location'),
      ('collection_hubs', 'capacity_kg'),
      ('products', 'supplier_traceability_notes'),
      ('products', 'approved_by'),
      ('products', 'material_change_note'),
      ('product_images', 'staging_bucket'),
      ('product_images', 'staging_path'),
      ('product_images', 'sha256_checksum'),
      ('product_images', 'uploaded_by'),
      ('product_images', 'reviewed_by'),
      ('product_images', 'rejection_reason'),
      ('awarded_verification_badges', 'quality_inspection_id'),
      ('awarded_verification_badges', 'lab_report_id'),
      ('awarded_verification_badges', 'seller_document_id'),
      ('awarded_verification_badges', 'awarded_by'),
      ('product_active_tags', 'application_id'),
      ('product_active_tags', 'evidence_ref_summary'),
      ('product_active_tags', 'assigned_by'),
      ('knowledge_articles', 'owner_user_id'),
      ('knowledge_articles', 'approved_by'),
      ('reviews', 'order_item_id'),
      ('reviews', 'customer_id'),
      ('seller_product_offers', 'reserved_capacity_base'),
      ('seller_product_offers', 'confirmed_capacity_base'),
      ('seller_product_offers', 'cancelled_capacity_base'),
      ('system_settings', 'updated_by'),
      ('customer_disclosures', 'disclosure_path')
    ) AS s(tbl, col)
  LOOP
    IF has_column_privilege('anon', format('public.%I', v_bad_col.tbl), v_bad_col.col, 'SELECT') THEN
      RAISE EXCEPTION 'FAIL [00017]: sensitive column %.% is readable by anon.', v_bad_col.tbl, v_bad_col.col;
    END IF;
  END LOOP;

  -- 6d. Verify ZERO PUBLIC grants remain on any of the 66 PLAZ tables
  SELECT COUNT(*) INTO v_public_grants
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.grantee = 0;
  IF v_public_grants <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unintended PUBLIC ACL entries remain on PLAZ tables.', v_public_grants;
  END IF;

  -- 6e. Verify ZERO TRUNCATE/REFERENCES/TRIGGER/(MAINTAIN on PG17+) remain for API roles
  SELECT COUNT(*) INTO v_extra_privs
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND (
       has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
       OR has_table_privilege(r.role_name, c.oid, 'REFERENCES')
       OR has_table_privilege(r.role_name, c.oid, 'TRIGGER')
       OR (v_is_pg17 AND has_table_privilege(r.role_name, c.oid, 'MAINTAIN'))
     );
  IF v_extra_privs <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % table-role pairs retain TRUNCATE/REFERENCES/TRIGGER/MAINTAIN.', v_extra_privs;
  END IF;

  -- 6f. Verify both public views exist with security_invoker = true, exact safe column count, and SELECT-only grants
  SELECT COUNT(*) INTO v_view_count
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relkind = 'v'
     AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
     AND c.reloptions @> ARRAY['security_invoker=true'];
  IF v_view_count <> 2 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected 2 security_invoker public views, got %.', v_view_count;
  END IF;

  SELECT COUNT(*) INTO v_view_bad
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated'), ('service_role')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'v'
     AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
     AND (
       NOT has_table_privilege(r.role_name, c.oid, 'SELECT')
       OR has_table_privilege(r.role_name, c.oid, 'INSERT')
       OR has_table_privilege(r.role_name, c.oid, 'UPDATE')
       OR has_table_privilege(r.role_name, c.oid, 'DELETE')
       OR has_table_privilege(r.role_name, c.oid, 'TRUNCATE')
       OR has_table_privilege(r.role_name, c.oid, 'REFERENCES')
       OR has_table_privilege(r.role_name, c.oid, 'TRIGGER')
       OR (v_is_pg17 AND has_table_privilege(r.role_name, c.oid, 'MAINTAIN'))
     );
  IF v_view_bad <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % view-role pairs have incorrect privileges on public views.', v_view_bad;
  END IF;

  IF EXISTS (
    SELECT 1 FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      CROSS JOIN LATERAL aclexplode(COALESCE(c.relacl, acldefault('r', c.relowner))) a
     WHERE n.nspname = 'public' AND c.relname IN ('public_seller_profiles', 'public_collection_hubs')
       AND a.grantee = 0
  ) THEN
    RAISE EXCEPTION 'FAIL [00017]: unintended PUBLIC grant found on public views.';
  END IF;

  IF (SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'public_seller_profiles') <> 9
     OR (SELECT COUNT(*) FROM information_schema.columns WHERE table_schema = 'public' AND table_name = 'public_collection_hubs') <> 9 THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected column count in public views (expected 9 each).';
  END IF;

  -- 6g. Verify public.spatial_ref_sys remains owned by supabase_admin with anon SELECT intact
  SELECT pg_get_userbyid(c.relowner), has_table_privilege('anon', c.oid, 'SELECT')
    INTO v_srs_owner, v_srs_select
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public' AND c.relname = 'spatial_ref_sys';
  IF v_srs_owner IS NOT NULL AND (v_srs_owner <> 'supabase_admin' OR NOT v_srs_select) THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected spatial_ref_sys state (owner=%, anon_select=%).', v_srs_owner, v_srs_select;
  END IF;

  -- 6h. Verify NO unexpected column-level ACLs for PUBLIC, authenticated, service_role, or anon non-SELECT
  SELECT COUNT(*) INTO v_bad_col_acl
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN LATERAL aclexplode(a.attacl) ac
    LEFT JOIN pg_roles r ON r.oid = ac.grantee
   WHERE n.nspname = 'public' AND c.relkind = 'r' AND c.relname <> 'spatial_ref_sys'
     AND a.attnum > 0 AND NOT a.attisdropped AND a.attacl IS NOT NULL
     AND (
       ac.grantee = 0
       OR r.rolname IN ('authenticated', 'service_role')
       OR (r.rolname = 'anon' AND ac.privilege_type <> 'SELECT')
     );
  IF v_bad_col_acl <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected column-level ACL entries found.', v_bad_col_acl;
  END IF;

  -- 6i. Verify anon has ZERO effective column SELECT across the 51 non-public tables
  SELECT COUNT(*) INTO v_anon_nonpub
    FROM pg_attribute a
    JOIN pg_class c ON c.oid = a.attrelid
    JOIN pg_namespace n ON n.oid = c.relnamespace
   WHERE n.nspname = 'public'
     AND c.relkind = 'r'
     AND a.attnum > 0 AND NOT a.attisdropped
     AND c.relname NOT IN (
       'awarded_verification_badges','collection_hubs','knowledge_articles',
       'offer_pack_variants','product_active_tags','product_categories',
       'product_images','product_tag_definitions','products','reviews',
       'seller_product_offers','sellers','subscription_plans',
       'system_settings','verification_badges',
       'public_seller_profiles','public_collection_hubs','spatial_ref_sys'
     )
     AND has_column_privilege('anon', c.oid, a.attnum, 'SELECT');
  IF v_anon_nonpub <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: anon has effective SELECT on % columns of non-public tables.', v_anon_nonpub;
  END IF;

  -- 6j. Verify NO sequence privileges leak to anon or authenticated in schema public
  SELECT COUNT(*) INTO v_seq_grants
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    CROSS JOIN (VALUES ('anon'), ('authenticated')) AS r(role_name)
   WHERE n.nspname = 'public' AND c.relkind = 'S'
     AND (
       has_sequence_privilege(r.role_name, c.oid, 'USAGE')
       OR has_sequence_privilege(r.role_name, c.oid, 'SELECT')
       OR has_sequence_privilege(r.role_name, c.oid, 'UPDATE')
     );
  IF v_seq_grants <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected sequence privileges granted to anon/authenticated.', v_seq_grants;
  END IF;

  -- 6k. Verify NO unexpected role-membership escalation among API roles and postgres
  SELECT COUNT(*) INTO v_bad_inherit
    FROM pg_auth_members m
    JOIN pg_roles grp ON grp.oid = m.roleid
    JOIN pg_roles mem ON mem.oid = m.member
   WHERE (mem.rolname = 'anon' AND grp.rolname IN ('authenticated', 'service_role', 'postgres'))
      OR (mem.rolname = 'authenticated' AND grp.rolname IN ('service_role', 'postgres'))
      OR (mem.rolname = 'service_role' AND grp.rolname = 'postgres');
  IF v_bad_inherit <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % unexpected API role-membership inheritance edges detected.', v_bad_inherit;
  END IF;

  -- 6l. Verify zero permissive USING (true) / WITH CHECK (true) policies exist in public,
  --     and verify complete policy metadata + normalized pg_policies.qual expressions
  --     for knowledge_articles.knowledge_read and offer_pack_variants.offer_variants_read.
  SELECT COUNT(*) INTO v_using_true
    FROM pg_policies
   WHERE schemaname = 'public'
     AND (
       lower(regexp_replace(COALESCE(qual, ''), '\s+', '', 'g')) = 'true'
       OR lower(regexp_replace(COALESCE(qual, ''), '\s+', '', 'g')) = '(true)'
       OR lower(regexp_replace(COALESCE(with_check, ''), '\s+', '', 'g')) = 'true'
       OR lower(regexp_replace(COALESCE(with_check, ''), '\s+', '', 'g')) = '(true)'
     );
  IF v_using_true <> 0 THEN
    RAISE EXCEPTION 'FAIL [00017]: % overly broad USING(true)/WITH CHECK(true) policies remain in schema public.', v_using_true;
  END IF;

  -- Exact check 1: public.knowledge_articles.knowledge_read
  -- Fails on missing policy, duplicate policy, unexpected cmd/permissive/roles/with_check, or weaker/altered qual.
  SELECT COUNT(*) INTO v_kr_count
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'knowledge_articles'
     AND policyname = 'knowledge_read';
  IF v_kr_count <> 1 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected exactly 1 knowledge_read policy on public.knowledge_articles (got %).', v_kr_count;
  END IF;

  SELECT permissive, cmd, roles, qual, with_check
    INTO v_kr_row
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'knowledge_articles'
     AND policyname = 'knowledge_read';

  IF v_kr_row.permissive <> 'PERMISSIVE'
     OR v_kr_row.cmd <> 'SELECT'
     OR v_kr_row.roles <> ARRAY['public']::name[]
     OR v_kr_row.with_check IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected knowledge_read metadata (permissive=%, cmd=%, roles=%, with_check=%).',
      v_kr_row.permissive, v_kr_row.cmd, v_kr_row.roles, v_kr_row.with_check;
  END IF;

  -- Normalize whitespace/formatting and `public.` prefix strictly for known PLAZ objects only
  -- (never strip arbitrary schema prefixes and never strip parentheses).
  v_kr_norm := COALESCE(v_kr_row.qual, '');
  v_kr_norm := lower(v_kr_norm);
  v_kr_norm := regexp_replace(v_kr_norm, '\s+', ' ', 'g');
  v_kr_norm := btrim(v_kr_norm);
  v_kr_norm := regexp_replace(v_kr_norm, '\(\s+', '(', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\s+\)', ')', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\s*,\s*', ',', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\many\s*\(', 'any (', 'g');
  v_kr_norm := regexp_replace(v_kr_norm, '\mexists\s*\(', 'exists (', 'g');
  v_kr_norm := regexp_replace(
    v_kr_norm,
    '\mpublic\.(is_admin\(|plaz_role\M|user_roles\M|knowledge_articles\M)',
    '\1',
    'g'
  );
  v_kr_norm := regexp_replace(v_kr_norm, '\mknowledge_articles\.audience_roles\M', 'audience_roles', 'g');

  -- Accept only the exact canonical PG deparsed forms (flattened 3-arg AND vs binary left-assoc AND,
  -- plus optional parens around EXISTS inside AND; boolean structure & every clause stay exact).
  v_kr_expected := ARRAY[
    '(is_admin() or ((status = ''published''::text) and (is_confidential_internal = false) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and (exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles)))))))))',
    '(is_admin() or (((status = ''published''::text) and (is_confidential_internal = false)) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and (exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles)))))))))',
    '(is_admin() or ((status = ''published''::text) and (is_confidential_internal = false) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles))))))))',
    '(is_admin() or (((status = ''published''::text) and (is_confidential_internal = false)) and (((auth.uid() is null) and (''customer''::plaz_role = any (audience_roles))) or ((auth.uid() is not null) and exists (select 1 from user_roles ur where ((ur.user_id = auth.uid()) and (ur.role = any (audience_roles))))))))'
  ];

  IF NOT (v_kr_norm = ANY(v_kr_expected)) THEN
    RAISE EXCEPTION 'FAIL [00017]: knowledge_read qual mismatch. normalized=[%]', v_kr_norm;
  END IF;

  -- Exact check 2: public.offer_pack_variants.offer_variants_read
  SELECT COUNT(*) INTO v_ov_count
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'offer_pack_variants'
     AND policyname = 'offer_variants_read';
  IF v_ov_count <> 1 THEN
    RAISE EXCEPTION 'FAIL [00017]: expected exactly 1 offer_variants_read policy on public.offer_pack_variants (got %).', v_ov_count;
  END IF;

  SELECT permissive, cmd, roles, qual, with_check
    INTO v_ov_row
    FROM pg_policies
   WHERE schemaname = 'public'
     AND tablename = 'offer_pack_variants'
     AND policyname = 'offer_variants_read';

  IF v_ov_row.permissive <> 'PERMISSIVE'
     OR v_ov_row.cmd <> 'SELECT'
     OR v_ov_row.roles <> ARRAY['public']::name[]
     OR v_ov_row.with_check IS NOT NULL THEN
    RAISE EXCEPTION 'FAIL [00017]: unexpected offer_variants_read metadata (permissive=%, cmd=%, roles=%, with_check=%).',
      v_ov_row.permissive, v_ov_row.cmd, v_ov_row.roles, v_ov_row.with_check;
  END IF;

  v_ov_norm := COALESCE(v_ov_row.qual, '');
  v_ov_norm := lower(v_ov_norm);
  v_ov_norm := regexp_replace(v_ov_norm, '\s+', ' ', 'g');
  v_ov_norm := btrim(v_ov_norm);
  v_ov_norm := regexp_replace(v_ov_norm, '\(\s+', '(', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\s+\)', ')', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\s*,\s*', ',', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\many\s*\(', 'any (', 'g');
  v_ov_norm := regexp_replace(v_ov_norm, '\mexists\s*\(', 'exists (', 'g');
  v_ov_norm := regexp_replace(
    v_ov_norm,
    '\mpublic\.(is_admin\(|current_seller_id\(|offer_status\M|seller_product_offers\M|offer_pack_variants\M)',
    '\1',
    'g'
  );
  v_ov_norm := regexp_replace(v_ov_norm, '\moffer_pack_variants\.offer_id\M', 'offer_id', 'g');

  v_ov_expected := ARRAY[
    'exists (select 1 from seller_product_offers o where ((o.id = offer_id) and ((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id()) or is_admin())))',
    'exists (select 1 from seller_product_offers o where ((o.id = offer_id) and (((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id())) or is_admin())))',
    '(exists (select 1 from seller_product_offers o where ((o.id = offer_id) and ((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id()) or is_admin()))))',
    '(exists (select 1 from seller_product_offers o where ((o.id = offer_id) and (((o.status = any (array[''open''::offer_status,''sold_out''::offer_status,''scheduled''::offer_status])) or (o.seller_id = current_seller_id())) or is_admin()))))'
  ];

  IF NOT (v_ov_norm = ANY(v_ov_expected)) THEN
    RAISE EXCEPTION 'FAIL [00017]: offer_variants_read qual mismatch. normalized=[%]', v_ov_norm;
  END IF;

  RAISE NOTICE 'PASS [00017]: exact 66-table privileges, exact 15-table anon column allowlists, exact metadata & qual for knowledge_read and offer_variants_read, 2 security_invoker views, 0 unexpected column/sequence/PUBLIC/extra/inheritance/USING(true) grants, and untouched spatial_ref_sys verified.';
END;
$$;

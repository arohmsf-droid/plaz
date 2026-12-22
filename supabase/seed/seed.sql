-- =============================================================================
-- PLAZ Reference Seed Data (Non-Fake Configuration & Master Catalog Data)
-- Idempotent via stable unique business keys (slug, code, key).
-- Zero promo discounts, zero platform subsidies, separate Lab & Organic badges.
-- =============================================================================

-- Initial 4 core marketplace categories (extensible for future categories)
INSERT INTO public.product_categories (name, slug, description, requires_cold_chain, requires_fssai, sort_order)
VALUES
  ('Snacks', 'snacks', 'Locally produced savory and sweet snacks with batch traceability.', FALSE, TRUE, 1),
  ('Dairy', 'dairy', 'Fresh milk, curd, ghee, paneer, and artisanal dairy requiring cold-chain handling.', TRUE, TRUE, 2),
  ('Meat', 'meat', 'Hygienically processed meat and poultry with strict cold-chain and FSSAI compliance.', TRUE, TRUE, 3),
  ('Fruits and Vegetables', 'fruits-and-vegetables', 'Farm-sourced fresh produce eligible for product-specific laboratory and separate organic verification (FSSAI not required where exempt). Cold-chain handling is configured per product.', FALSE, FALSE, 4)
ON CONFLICT (slug) DO NOTHING;

-- Verification badge definitions (system-owned; product-specific; Lab & Organic strictly separate!)
-- Uses ON CONFLICT DO UPDATE so repeated seed runs converge system-owned badge definitions.
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection,
  requires_organic_certificate, regulatory_only_if_fssai_category, validity_days
)
VALUES
  (
    'PLAZ_FSSAI_VERIFIED',
    'FSSAI Verified',
    'fssai_regulatory',
    'Seller regulatory/FSSAI documentation has been checked and approved by PLAZ compliance staff.',
    'shield-check',
    TRUE, FALSE, FALSE, FALSE, FALSE, 365
  ),
  (
    'PLAZ_LAB_VERIFIED',
    'Lab Evidence Verified',
    'lab_testing',
    'Product-specific badge backed by an approved accredited laboratory report covering defined safety/quality parameters. FSSAI documentation is required only for FSSAI-regulated categories; Fruits and Vegetables qualify via valid product lab reports. Does NOT establish organic status.',
    'flask-conical',
    TRUE, TRUE, FALSE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_ORGANIC_VERIFIED',
    'Organic Certified',
    'supplier_traceability',
    'Separate product-specific badge backed by an approved, valid organic certificate covering the product/facility scope. Laboratory testing alone does NOT certify organic status.',
    'leaf',
    FALSE, FALSE, FALSE, TRUE, FALSE, 180
  ),
  (
    'PLAZ_HYGIENE_VERIFIED',
    'Hygiene & Process Verified',
    'plaz_hygiene_process',
    'Facility and handling processes passed PLAZ hygiene inspection checklist.',
    'sparkles',
    TRUE, FALSE, TRUE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_TRACEABLE_ORIGIN',
    'Supplier Traceability Verified',
    'supplier_traceability',
    'Source farm, processor, or supplier lineage has been documented and verified.',
    'map-pin-check',
    FALSE, FALSE, TRUE, FALSE, FALSE, 180
  )
ON CONFLICT (code) DO UPDATE SET
  name = EXCLUDED.name,
  category = EXCLUDED.category,
  description = EXCLUDED.description,
  icon_name = EXCLUDED.icon_name,
  requires_regulatory_document = EXCLUDED.requires_regulatory_document,
  requires_lab_report = EXCLUDED.requires_lab_report,
  requires_facility_inspection = EXCLUDED.requires_facility_inspection,
  requires_organic_certificate = EXCLUDED.requires_organic_certificate,
  regulatory_only_if_fssai_category = EXCLUDED.regulatory_only_if_fssai_category,
  validity_days = EXCLUDED.validity_days,
  is_active = TRUE;

-- Initial subscription plan templates (free and paid tiers; editable by Admin)
INSERT INTO public.subscription_plans (code, name, audience, billing_interval, price_inr, benefits_json)
VALUES
  ('CUST_FREE', 'Customer Standard', 'customer', 'monthly', 0, '{"priority_slots": false}'::jsonb),
  ('SELLER_STARTER', 'Seller Starter', 'seller', 'monthly', 0, '{"max_active_products": 25}'::jsonb)
ON CONFLICT (code) DO NOTHING;

-- Initial baseline system settings (non-secret operational defaults)
INSERT INTO public.system_settings (key, value_json, description, is_public)
VALUES
  ('marketplace.wallet_enabled', 'false'::jsonb, 'Stored-value customer wallet disabled pending regulatory compliance review.', TRUE),
  ('commercial.promotional_discounts_enabled', 'false'::jsonb, 'Promotional discounts disabled for initial launch.', TRUE),
  ('commercial.platform_subsidies_enabled', 'false'::jsonb, 'Platform delivery subsidies disabled for initial launch.', TRUE),
  ('verification.expiry_warning_days', '[30, 14, 7]'::jsonb, 'Days prior to document/lab report expiry to emit reminders.', FALSE),
  ('logistics.default_volumetric_divisor', '5000'::jsonb, 'Default cm3/kg volumetric weight divisor.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Indicative launch commission baseline (percentage-only, idempotent via unique code!)
INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_FRUITS_VEG_4PCT', 'Launch Baseline: Fruits & Vegetables (4%)', id, 'percentage', 4, TRUE
  FROM public.product_categories WHERE slug = 'fruits-and-vegetables'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_DAIRY_5PCT', 'Launch Baseline: Dairy (5%)', id, 'percentage', 5, TRUE
  FROM public.product_categories WHERE slug = 'dairy'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_MEAT_6PCT', 'Launch Baseline: Meat (6%)', id, 'percentage', 6, TRUE
  FROM public.product_categories WHERE slug = 'meat'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

INSERT INTO public.seller_commissions (code, name, category_id, commission_type, value, is_active)
SELECT 'LAUNCH_SNACKS_8PCT', 'Launch Baseline: Snacks (8%)', id, 'percentage', 8, TRUE
  FROM public.product_categories WHERE slug = 'snacks'
ON CONFLICT (code) WHERE code IS NOT NULL DO NOTHING;

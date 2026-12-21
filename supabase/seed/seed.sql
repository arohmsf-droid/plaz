-- =============================================================================
-- PLAZ Reference Seed Data (Non-Fake Configuration & Master Catalog Data)
-- Contains ONLY structural reference records: categories, badge definitions,
-- and initial configurable template rules (adjust via Admin Portal).
-- =============================================================================

-- Initial 4 core marketplace categories (extensible for clothing, household, toys, etc.)
INSERT INTO public.product_categories (name, slug, description, requires_cold_chain, requires_fssai, sort_order)
VALUES
  ('Snacks', 'snacks', 'Locally produced savory and sweet snacks with batch traceability.', FALSE, TRUE, 1),
  ('Dairy', 'dairy', 'Fresh milk, curd, ghee, paneer, and artisanal dairy requiring cold-chain handling.', TRUE, TRUE, 2),
  ('Meat', 'meat', 'Hygienically processed meat and poultry with strict cold-chain and FSSAI compliance.', TRUE, TRUE, 3),
  ('Fruits and Vegetables', 'fruits-and-vegetables', 'Farm-sourced fresh produce with origin traceability and optional residue testing.', TRUE, FALSE, 4)
ON CONFLICT (slug) DO NOTHING;

-- Verification badge definitions (awarded strictly after evidence approval)
INSERT INTO public.verification_badges (
  code, name, category, description, icon_name,
  requires_regulatory_document, requires_lab_report, requires_facility_inspection, validity_days
)
VALUES
  (
    'PLAZ_FSSAI_VERIFIED',
    'FSSAI Verified',
    'fssai_regulatory',
    'Seller regulatory/FSSAI documentation has been checked and approved by PLAZ compliance staff.',
    'shield-check',
    TRUE, FALSE, FALSE, 365
  ),
  (
    'PLAZ_LAB_VERIFIED',
    'Lab Evidence Verified',
    'lab_testing',
    'Backed by an approved accredited laboratory report covering defined safety/quality parameters.',
    'flask-conical',
    TRUE, TRUE, FALSE, 180
  ),
  (
    'PLAZ_HYGIENE_VERIFIED',
    'Hygiene & Process Verified',
    'plaz_hygiene_process',
    'Facility and handling processes passed PLAZ hygiene inspection checklist.',
    'sparkles',
    TRUE, FALSE, TRUE, 180
  ),
  (
    'PLAZ_TRACEABLE_ORIGIN',
    'Supplier Traceability Verified',
    'supplier_traceability',
    'Source farm, processor, or supplier lineage has been documented and verified.',
    'map-pin-check',
    FALSE, FALSE, TRUE, 180
  )
ON CONFLICT (code) DO NOTHING;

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
  ('verification.expiry_warning_days', '[30, 14, 7]'::jsonb, 'Days prior to document/lab report expiry to emit reminders.', FALSE),
  ('logistics.default_volumetric_divisor', '5000'::jsonb, 'Default cm3/kg volumetric weight divisor.', FALSE)
ON CONFLICT (key) DO NOTHING;

-- Indicative launch commission baseline (Master Brief §11 — Admin configurable)
INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Fruits & Vegetables (4%)', id, 'percentage', 4, TRUE
FROM public.product_categories WHERE slug = 'fruits-and-vegetables'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Fruits & Vegetables (4%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Dairy (5%)', id, 'percentage', 5, TRUE
FROM public.product_categories WHERE slug = 'dairy'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Dairy (5%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Meat (6%)', id, 'percentage', 6, TRUE
FROM public.product_categories WHERE slug = 'meat'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Meat (6%)');

INSERT INTO public.seller_commissions (name, category_id, commission_type, value, is_active)
SELECT 'Launch Baseline: Snacks (8%)', id, 'percentage', 8, TRUE
FROM public.product_categories WHERE slug = 'snacks'
AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Launch Baseline: Snacks (8%)');

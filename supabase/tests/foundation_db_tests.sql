-- =============================================================================
-- PLAZ Complete Database Foundation Test Suite (Real PostgreSQL Execution)
-- Covers:
--   1. All 11 RBAC roles + anon + service_role
--   2. Cross-customer, cross-seller, cross-partner & hub isolation
--   3. Admin->super_admin escalation block & staff duty separation
--   4. Sensitive docs (identity & private_legal), payments, ledger, audit redaction
--   5. Decision #1: Zero promo discounts / zero subsidies / pct commission <= 100%
--   6. Decision #2: Negative settlement auto on_hold, no carry-forward, maker-checker
--   7. Decision #3: F&V Lab eligibility (no FSSAI), strict Organic vs Lab separation,
--      product-specific matching, approve/more_info/reject, live expiry/revocation
--   8. Financial double-entry balanced journals, duplicate capture, refund cap,
--      late payment exception_oversold persistence, ON DELETE RESTRICT
--   9. Phone-only OTP (email IS NULL), cart NULLS NOT DISTINCT, notification guard
--  10. Legal erasure PII redaction, legal hold lock, background_jobs lease claim
-- Wrapped in BEGIN ... ROLLBACK (leaves database completely clean).
-- =============================================================================

\set ON_ERROR_STOP on
BEGIN;

CREATE OR REPLACE FUNCTION pg_temp.assert_true(p_cond BOOLEAN, p_label TEXT)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  IF NOT COALESCE(p_cond, FALSE) THEN
    RAISE EXCEPTION 'TEST FAIL: %', p_label;
  END IF;
  RAISE NOTICE 'PASS: %', p_label;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.assert_error(
  p_actual_state TEXT,
  p_actual_errm  TEXT,
  p_expect_state TEXT,
  p_expect_like  TEXT,
  p_label        TEXT
)
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  IF p_actual_state IS NULL THEN
    RAISE EXCEPTION 'TEST FAIL: % (expected SQLSTATE % matching "%", but NO error was raised)',
      p_label, p_expect_state, p_expect_like;
  END IF;
  IF p_actual_state <> p_expect_state THEN
    RAISE EXCEPTION 'TEST FAIL: % (expected SQLSTATE %, got %: %)',
      p_label, p_expect_state, p_actual_state, p_actual_errm;
  END IF;
  IF p_expect_like IS NOT NULL AND COALESCE(p_actual_errm, '') NOT ILIKE p_expect_like THEN
    RAISE EXCEPTION 'TEST FAIL: % (SQLSTATE % matched, but message did not match "%": %)',
      p_label, p_actual_state, p_expect_like, p_actual_errm;
  END IF;
  RAISE NOTICE 'PASS: % [SQLSTATE %: %]', p_label, p_actual_state, p_actual_errm;
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.set_actor(p_uid UUID, p_role TEXT DEFAULT 'authenticated')
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims',
    CASE WHEN p_uid IS NULL THEN '{}' ELSE jsonb_build_object('sub', p_uid::TEXT, 'role', p_role)::TEXT END,
    true);
  PERFORM set_config('request.jwt.claim.sub', COALESCE(p_uid::TEXT, ''), true);
  EXECUTE format('SET LOCAL ROLE %I', p_role);
END;
$$;

CREATE OR REPLACE FUNCTION pg_temp.reset_actor()
RETURNS VOID LANGUAGE plpgsql AS $$
BEGIN
  PERFORM set_config('request.jwt.claims', '', true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  RESET ROLE;
END;
$$;

-- Create synthetic isolated test actors (UUIDs deterministic for debugging)
DO $$
DECLARE
  u_super   UUID := '10000000-0000-4000-8000-000000000001';
  u_admin   UUID := '10000000-0000-4000-8000-000000000002';
  u_ops     UUID := '10000000-0000-4000-8000-000000000003';
  u_hub     UUID := '10000000-0000-4000-8000-000000000004';
  u_insp    UUID := '10000000-0000-4000-8000-000000000005';
  u_rev     UUID := '10000000-0000-4000-8000-000000000006';
  u_fin     UUID := '10000000-0000-4000-8000-000000000007';
  u_fin2    UUID := '10000000-0000-4000-8000-000000000012';
  u_sup     UUID := '10000000-0000-4000-8000-000000000008';
  u_sell_a  UUID := '10000000-0000-4000-8000-000000000009';
  u_sell_b  UUID := '10000000-0000-4000-8000-000000000010';
  u_cust_a  UUID := '10000000-0000-4000-8000-000000000011';
  u_cust_b  UUID := '10000000-0000-4000-8000-000000000013';
  u_part_a  UUID := '10000000-0000-4000-8000-000000000014';
  u_part_b  UUID := '10000000-0000-4000-8000-000000000015';
  u_phone   UUID := '10000000-0000-4000-8000-000000000016';

  v_sell_a  UUID; v_sell_b UUID; v_cust_a UUID; v_cust_b UUID;
  v_part_a  UUID; v_part_b UUID; v_hub_a UUID; v_hub_b UUID;
  v_cat_fv  UUID; v_cat_dairy UUID;
  v_prod_fv UUID; v_prod_dairy UUID; v_prod_b UUID;
  v_doc_id  UUID; v_doc_priv UUID; v_doc_org UUID; v_doc_fssai UUID;
  v_lab_fv  UUID; v_lab_dairy UUID; v_lab_bad_id UUID := gen_random_uuid(); v_fac_a UUID;
  v_badge_lab UUID; v_badge_org UUID;
  v_award_fv_lab UUID; v_award_fv_org UUID;
  v_offer_a UUID; v_var_a UUID; v_res_a UUID; v_res_exp UUID;
  v_order_a UUID; v_oi_a UUID; v_pay_a UUID; v_ref_a UUID; v_ref_b UUID;
  v_ship_a UUID; v_assign_a UUID;
  v_stl_neg UUID; v_stl_next UUID;
  v_ist_today DATE := (NOW() AT TIME ZONE 'Asia/Kolkata')::DATE;
  v_know_staff UUID; v_know_pub UUID;
  v_mc_id UUID; v_tag_app UUID; v_notif_a UUID;
  v_cart_a UUID; v_rep_id UUID; v_job1 UUID; v_job2 UUID;
  v_img_a UUID; v_oe_a UUID; v_smedia_a UUID; v_insp_a UUID; v_disc_a UUID;
  v_j JSONB; v_cnt INT; v_cnt_before INT; v_txt TEXT;
  v_err_state TEXT; v_err_msg TEXT;
BEGIN
  -- ---------------------------------------------------------------------------
  -- SETUP (as superuser / postgres; simulates controlled Auth + onboarding)
  -- ---------------------------------------------------------------------------
  INSERT INTO auth.users (id, email, phone, raw_user_meta_data) VALUES
    (u_super, 'super@test.plaz', NULL, '{"full_name":"Super Admin"}'),
    (u_admin, 'admin@test.plaz', NULL, '{"full_name":"Admin"}'),
    (u_ops,   'ops@test.plaz',   NULL, '{"full_name":"Ops Manager"}'),
    (u_hub,   'hub@test.plaz',   NULL, '{"full_name":"Hub Manager"}'),
    (u_insp,  'insp@test.plaz',  NULL, '{"full_name":"Inspector"}'),
    (u_rev,   'rev@test.plaz',   NULL, '{"full_name":"Reviewer"}'),
    (u_fin,   'fin@test.plaz',   NULL, '{"full_name":"Finance 1"}'),
    (u_fin2,  'fin2@test.plaz',  NULL, '{"full_name":"Finance 2"}'),
    (u_sup,   'sup@test.plaz',   NULL, '{"full_name":"Support"}'),
    (u_sell_a,'sella@test.plaz', NULL, '{"full_name":"Seller A"}'),
    (u_sell_b,'sellb@test.plaz', NULL, '{"full_name":"Seller B"}'),
    (u_cust_a,'custa@test.plaz', NULL, '{"full_name":"Customer A"}'),
    (u_cust_b,'custb@test.plaz', NULL, '{"full_name":"Customer B"}'),
    (u_part_a,'parta@test.plaz', NULL, '{"full_name":"Partner A"}'),
    (u_part_b,'partb@test.plaz', NULL, '{"full_name":"Partner B"}'),
    (u_phone, NULL, '+919876543210', '{"full_name":"Phone Only User"}');

  -- TEST: Phone-only OTP user synced cleanly into public.users with email IS NULL
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.users WHERE id = u_phone AND email IS NULL AND phone = '+919876543210'),
    'T01: phone-only OTP signup (email IS NULL) synced via auth.users trigger'
  );

  INSERT INTO public.user_roles (user_id, role) VALUES
    (u_super, 'super_admin'), (u_admin, 'admin'), (u_ops, 'ops_manager'),
    (u_hub, 'hub_manager'), (u_insp, 'quality_inspector'), (u_rev, 'verification_reviewer'),
    (u_fin, 'finance_manager'), (u_fin2, 'finance_manager'), (u_sup, 'support_agent'),
    (u_sell_a, 'seller'), (u_sell_b, 'seller'),
    (u_cust_a, 'customer'), (u_cust_b, 'customer'),
    (u_part_a, 'delivery_partner'), (u_part_b, 'delivery_partner');

  INSERT INTO public.customers (user_id, default_city, default_state) VALUES (u_cust_a, 'Bengaluru', 'KA') RETURNING id INTO v_cust_a;
  INSERT INTO public.customers (user_id, default_city, default_state) VALUES (u_cust_b, 'Mumbai', 'MH') RETURNING id INTO v_cust_b;

  INSERT INTO public.sellers (
    user_id, business_name, slug, status, business_phone, business_email,
    address_line_1, city, state, postal_code, gstin, fssai_license_number,
    payout_account_last4, payout_ifsc, payout_verified
  ) VALUES (
    u_sell_a, 'Fresh Farm A', 'fresh-farm-a', 'active', '+919000000001', 'sella@test.plaz',
    '1 Farm Rd', 'Bengaluru', 'KA', '560001', '29ABCDE1234F1Z5', '12345678901234',
    '4321', 'HDFC0001234', TRUE
  ) RETURNING id INTO v_sell_a;

  INSERT INTO public.sellers (
    user_id, business_name, slug, status, business_phone, business_email,
    address_line_1, city, state, postal_code
  ) VALUES (
    u_sell_b, 'Dairy B', 'dairy-b', 'active', '+919000000002', 'sellb@test.plaz',
    '2 Dairy Ln', 'Bengaluru', 'KA', '560002'
  ) RETURNING id INTO v_sell_b;

  INSERT INTO public.collection_hubs (code, name, hub_type, address_line_1, city, state, postal_code, location, contact_phone)
  VALUES ('HUB-A', 'Hub Alpha', 'origin', '10 Hub St', 'Bengaluru', 'KA', '560003', ST_GeogFromText('POINT(77.59 12.97)'), '+918000000001')
  RETURNING id INTO v_hub_a;
  INSERT INTO public.collection_hubs (code, name, hub_type, address_line_1, city, state, postal_code, location, contact_phone)
  VALUES ('HUB-B', 'Hub Beta', 'destination', '20 Hub St', 'Mumbai', 'MH', '400001', ST_GeogFromText('POINT(72.87 19.07)'), '+918000000002')
  RETURNING id INTO v_hub_b;

  INSERT INTO public.hub_staff (user_id, hub_id, is_active) VALUES (u_hub, v_hub_a, TRUE);

  INSERT INTO public.delivery_partners (user_id, partner_code, home_hub_id, vehicle_type, status)
  VALUES (u_part_a, 'DP-A', v_hub_a, 'ev_van', 'active') RETURNING id INTO v_part_a;
  INSERT INTO public.delivery_partners (user_id, partner_code, home_hub_id, vehicle_type, status)
  VALUES (u_part_b, 'DP-B', v_hub_b, 'bike', 'active') RETURNING id INTO v_part_b;

  SELECT id INTO v_cat_fv FROM public.product_categories WHERE slug = 'fruits-and-vegetables';
  SELECT id INTO v_cat_dairy FROM public.product_categories WHERE slug = 'dairy';
  SELECT id INTO v_badge_lab FROM public.verification_badges WHERE code = 'PLAZ_LAB_VERIFIED';
  SELECT id INTO v_badge_org FROM public.verification_badges WHERE code = 'PLAZ_ORGANIC_VERIFIED';

  INSERT INTO public.products (seller_id, category_id, sku, name, slug, net_weight_kg, base_price_inr, approval_status, is_active)
  VALUES (v_sell_a, v_cat_fv, 'FV-TOM-1', 'Heirloom Tomatoes', 'heirloom-tomatoes', 1.000, 120.00, 'approved', TRUE)
  RETURNING id INTO v_prod_fv;
  INSERT INTO public.products (seller_id, category_id, sku, name, slug, net_weight_kg, base_price_inr, approval_status, is_active)
  VALUES (v_sell_a, v_cat_dairy, 'DY-MILK-1', 'Fresh Milk', 'fresh-milk', 1.000, 80.00, 'approved', TRUE)
  RETURNING id INTO v_prod_dairy;
  INSERT INTO public.products (seller_id, category_id, sku, name, slug, net_weight_kg, base_price_inr, approval_status, is_active)
  VALUES (v_sell_b, v_cat_dairy, 'DY-GHEE-1', 'A2 Ghee', 'a2-ghee', 0.500, 650.00, 'approved', TRUE)
  RETURNING id INTO v_prod_b;

  -- TEST T02: Audit log PII redaction (secrets/PAN/IFSC/GSTIN/FSSAI redacted in audit_logs!)
  SELECT after_state->>'payout_ifsc' INTO v_txt
    FROM public.audit_logs
   WHERE entity_table = 'sellers' AND entity_id = v_sell_a::TEXT
   ORDER BY created_at DESC LIMIT 1;
  PERFORM pg_temp.assert_true(v_txt = '[REDACTED]', 'T02: audit_logs redacts sensitive seller payout_ifsc');

  -- Facilities & documents
  INSERT INTO public.seller_facilities (seller_id, facility_type, name, address_line_1, city, state, postal_code)
  VALUES (v_sell_a, 'farm', 'Green Acre Farm', '1 Farm Rd', 'Bengaluru', 'KA', '560001')
  RETURNING id INTO v_fac_a;

  v_doc_id := gen_random_uuid();
  INSERT INTO public.seller_documents (id, seller_id, document_type, document_number, document_scope, bucket_name, storage_path, mime_type, file_size_bytes, status, scan_status)
  VALUES (v_doc_id, v_sell_a, 'pan', 'ABCDE1234F', 'identity', 'identity-documents', v_sell_a::TEXT || '/' || v_doc_id::TEXT || '.pdf', 'application/pdf', 1024, 'approved', 'clean');

  v_doc_priv := gen_random_uuid();
  INSERT INTO public.seller_documents (id, seller_id, document_type, document_number, document_scope, bucket_name, storage_path, mime_type, file_size_bytes, status, scan_status)
  VALUES (v_doc_priv, v_sell_a, 'court_order', 'PRIV-999', 'private_legal', 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_doc_priv::TEXT || '.pdf', 'application/pdf', 1024, 'approved', 'clean');

  v_doc_org := gen_random_uuid();
  INSERT INTO public.seller_documents (id, seller_id, document_type, document_number, document_scope, facility_id, certification_scope, bucket_name, storage_path, mime_type, file_size_bytes, issued_at, expires_at, status, scan_status)
  VALUES (v_doc_org, v_sell_a, 'organic_certificate', 'ORG-2026-01', 'farm_production', v_fac_a, 'Tomatoes grown at Green Acre Farm', 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_doc_org::TEXT || '.pdf', 'application/pdf', 2048, CURRENT_DATE - 10, CURRENT_DATE + 120, 'approved', 'clean');

  v_doc_fssai := gen_random_uuid();
  INSERT INTO public.seller_documents (id, seller_id, document_type, document_number, document_scope, facility_id, bucket_name, storage_path, mime_type, file_size_bytes, issued_at, expires_at, status, scan_status)
  VALUES (v_doc_fssai, v_sell_a, 'fssai_license', '12345678901234', 'regulatory', v_fac_a, 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_doc_fssai::TEXT || '.pdf', 'application/pdf', 2048, CURRENT_DATE - 10, CURRENT_DATE + 200, 'approved', 'clean');

  v_lab_fv := gen_random_uuid();
  INSERT INTO public.lab_reports (id, seller_id, product_id, lab_name, report_number, bucket_name, storage_path, reported_at, expires_at, status, scan_status)
  VALUES (v_lab_fv, v_sell_a, v_prod_fv, 'NABL Agro Lab', 'LAB-FV-001', 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_lab_fv::TEXT || '.pdf', CURRENT_DATE - 5, CURRENT_DATE + 100, 'approved', 'clean');

  v_lab_dairy := gen_random_uuid();
  INSERT INTO public.lab_reports (id, seller_id, product_id, lab_name, report_number, bucket_name, storage_path, reported_at, expires_at, status, scan_status)
  VALUES (v_lab_dairy, v_sell_a, v_prod_dairy, 'NABL Dairy Lab', 'LAB-DY-001', 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_lab_dairy::TEXT || '.pdf', CURRENT_DATE - 5, CURRENT_DATE + 100, 'approved', 'clean');

  -- ---------------------------------------------------------------------------
  -- TEST GROUP A: RBAC, ESCALATION, CROSS-TENANT & PRIVACY
  -- ---------------------------------------------------------------------------
  -- T03: admin CANNOT grant super_admin (C-02)
  PERFORM pg_temp.set_actor(u_admin, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.user_roles (user_id, role) VALUES (u_admin, 'super_admin');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, '42501', '%row-level security policy%',
    'T03: admin CANNOT escalate self to super_admin on user_roles');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.user_roles WHERE user_id = u_admin AND role = 'super_admin'),
    'T03-post: admin still has no super_admin role after rejection'
  );

  -- T04: authenticated customer CANNOT read raw public.sellers PII of active seller (C-03)
  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.sellers WHERE id = v_sell_a;
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T04a: customer blocked from raw public.sellers row');
  SELECT COUNT(*) INTO v_cnt FROM public.public_seller_profiles WHERE id = v_sell_a;
  PERFORM pg_temp.assert_true(v_cnt = 1, 'T04b: customer CAN read active seller via public_seller_profiles view');
  PERFORM pg_temp.reset_actor();

  -- T05: logistics_rate_rules blocked for customer & seller; calculate_delivery_quote hides ratios (C-04)
  INSERT INTO public.logistics_rate_rules (
    name, scope, base_fee_inr, per_kg_rate_inr, per_km_rate_inr,
    plaz_subsidy_ratio, seller_share_ratio, min_charge_inr, is_active
  ) VALUES ('Same City Launch', 'same_city', 25.00, 10.00, 2.00, 0, 0.25, 25.00, TRUE);

  -- TEST T05a: Non-zero plaz_subsidy_ratio rejected (Decision #1)
  SELECT COUNT(*) INTO v_cnt_before FROM public.logistics_rate_rules;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.logistics_rate_rules (name, scope, plaz_subsidy_ratio, seller_share_ratio)
    VALUES ('Bad Subsidy', 'same_state', 0.20, 0.10);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%PLAZ delivery subsidy ratio must be 0%',
    'T05a: Decision #1 rejects plaz_subsidy_ratio > 0');
  PERFORM pg_temp.assert_true(
    (SELECT COUNT(*) FROM public.logistics_rate_rules) = v_cnt_before
    AND NOT EXISTS (SELECT 1 FROM public.logistics_rate_rules WHERE name = 'Bad Subsidy'),
    'T05a-post: logistics_rate_rules unchanged after subsidy rejection'
  );

  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.logistics_rate_rules;
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T05b: customer blocked from logistics_rate_rules');
  v_j := public.calculate_delivery_quote('same_city', v_cat_fv, 1.5, 20, 20, 20, 5, FALSE);
  PERFORM pg_temp.assert_true(
    (v_j ? 'customer_delivery_charge_inr') AND NOT (v_j ? 'plaz_subsidy_ratio') AND NOT (v_j ? 'seller_share_ratio'),
    'T05c: calculate_delivery_quote returns customer charge ONLY without internal ratios'
  );
  PERFORM pg_temp.reset_actor();

  -- T06: Multi-seller order leak fixed (C-05)
  INSERT INTO public.orders (
    order_number, customer_id, delivery_address_snapshot, status,
    items_subtotal_inr, discount_inr, platform_subsidy_inr, customer_platform_fee_inr,
    customer_delivery_charge_inr, tax_inr, grand_total_inr
  ) VALUES (
    'ORD-TEST-001', v_cust_a, '{"city":"Bengaluru","state":"KA","postal_code":"560001","address_line_1":"SECRET HOME"}'::jsonb,
    'pending_payment', 500.00, 0, 0, 0, 40.00, 25.00, 565.00
  ) RETURNING id INTO v_order_a;

  INSERT INTO public.order_items (
    order_id, seller_id, product_id, product_name_snapshot,
    unit_price_inr, quantity, line_subtotal_inr, commission_inr, fulfilment_status, delivered_at
  ) VALUES (
    v_order_a, v_sell_a, v_prod_fv, 'Heirloom Tomatoes',
    125.00, 4, 500.00, 20.00, 'delivered', NOW()
  ) RETURNING id INTO v_oi_a;

  PERFORM pg_temp.set_actor(u_sell_a, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.orders WHERE id = v_order_a;
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T06a: seller CANNOT read raw orders row (no address snapshot leak)');
  SELECT COUNT(*) INTO v_cnt FROM public.seller_order_summary WHERE order_id = v_order_a;
  PERFORM pg_temp.assert_true(v_cnt = 1, 'T06b: seller CAN read safe seller_order_summary for own item');
  PERFORM pg_temp.reset_actor();

  -- T07: Cross-seller product hijacking blocked by composite FK (H-14)
  IF NOT EXISTS (SELECT 1 FROM public.products WHERE id = v_prod_b AND seller_id = v_sell_b) THEN
    RAISE EXCEPTION 'SETUP FAIL [T07]: expected Seller B product fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.lab_reports (id, seller_id, product_id, lab_name, report_number, bucket_name, storage_path, reported_at)
    VALUES (v_lab_bad_id, v_sell_a, v_prod_b, 'Bad Lab', 'LAB-X-01', 'verification-documents', v_sell_a::TEXT || '/originals/seller_docs/' || v_lab_bad_id::TEXT || '.pdf', CURRENT_DATE);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, '23503', '%fk_lab_reports_product_seller%',
    'T07: cross-seller lab_report onto Seller B product blocked by composite FK');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.lab_reports WHERE id = v_lab_bad_id),
    'T07-post: rejected cross-seller lab report was not persisted'
  );

  -- T08: identity & private_legal documents blocked from quality_inspector & verification_reviewer (H-09)
  PERFORM pg_temp.set_actor(u_rev, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.seller_documents WHERE id IN (v_doc_id, v_doc_priv);
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T08a: verification_reviewer blocked from identity & private_legal documents');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.set_actor(u_insp, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.seller_documents WHERE id IN (v_doc_id, v_doc_priv);
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T08b: quality_inspector blocked from identity & private_legal documents');
  PERFORM pg_temp.reset_actor();

  -- T09: Delivery partner payout/OTP guard (C-06)
  INSERT INTO public.logistics_shipments (
    tracking_number, order_id, seller_id, origin_hub_id, destination_hub_id,
    scope, actual_weight_kg, volumetric_weight_kg, chargeable_weight_kg,
    gross_logistics_cost_inr, plaz_subsidy_inr, seller_share_inr, customer_delivery_charge_inr
  ) VALUES (
    'TRK-001', v_order_a, v_sell_a, v_hub_a, v_hub_b,
    'interstate', 2.0, 0, 2.0, 100.00, 0, 20.00, 80.00
  ) RETURNING id INTO v_ship_a;

  INSERT INTO public.delivery_assignments (shipment_id, delivery_partner_id, assignment_type, hub_id, status, partner_payout_inr)
  VALUES (v_ship_a, v_part_a, 'last_mile', v_hub_a, 'assigned', 35.00)
  RETURNING id INTO v_assign_a;

  IF NOT EXISTS (SELECT 1 FROM public.delivery_assignments WHERE id = v_assign_a AND partner_payout_inr = 35.00 AND delivery_otp_verified = FALSE) THEN
    RAISE EXCEPTION 'SETUP FAIL [T09]: expected delivery assignment fixture missing.';
  END IF;
  PERFORM pg_temp.set_actor(u_part_a, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.delivery_assignments SET partner_payout_inr = 9999.00 WHERE id = v_assign_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%cannot modify assignment identity, payout%',
    'T09a: partner blocked from modifying partner_payout_inr');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.delivery_assignments SET delivery_otp_verified = TRUE WHERE id = v_assign_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%cannot modify assignment identity, payout%',
    'T09b: partner blocked from self-verifying delivery OTP');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (SELECT partner_payout_inr = 35.00 AND delivery_otp_verified = FALSE FROM public.delivery_assignments WHERE id = v_assign_a),
    'T09-post: delivery assignment payout and OTP unchanged after rejections'
  );

  -- T10: Partner B isolated from Partner A assignment; Hub manager scoped to HUB-A only
  PERFORM pg_temp.set_actor(u_part_b, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.delivery_assignments WHERE id = v_assign_a;
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T10a: Partner B cannot see Partner A assignment');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.set_actor(u_hub, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.logistics_shipments WHERE id = v_ship_a;
  PERFORM pg_temp.assert_true(v_cnt = 1, 'T10b: Hub manager can access assigned HUB-A shipment');
  PERFORM pg_temp.reset_actor();

  -- T11: knowledge_articles enforces audience_roles for staff too
  INSERT INTO public.knowledge_articles (slug, title, body_markdown, audience_roles, is_confidential_internal, status)
  VALUES ('fin-sop-internal', 'Finance Only SOP', 'Secret', ARRAY['finance_manager']::public.plaz_role[], TRUE, 'published')
  RETURNING id INTO v_know_staff;
  INSERT INTO public.knowledge_articles (slug, title, body_markdown, audience_roles, is_confidential_internal, status)
  VALUES ('cust-faq', 'Customer FAQ', 'Hello', ARRAY['customer']::public.plaz_role[], FALSE, 'published')
  RETURNING id INTO v_know_pub;

  PERFORM pg_temp.set_actor(u_sup, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.knowledge_articles WHERE id = v_know_staff;
  PERFORM pg_temp.assert_true(v_cnt = 0, 'T11a: support_agent blocked from finance-only confidential SOP');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.set_actor(u_fin, 'authenticated');
  SELECT COUNT(*) INTO v_cnt FROM public.knowledge_articles WHERE id = v_know_staff;
  PERFORM pg_temp.assert_true(v_cnt = 1, 'T11b: finance_manager can read finance-only SOP');
  PERFORM pg_temp.reset_actor();

  -- T12: Maker-checker blocks self-approval & spoofing requested_by (H-04)
  PERFORM pg_temp.set_actor(u_fin, 'authenticated');
  INSERT INTO public.maker_checker_approvals (action_type, entity_table, entity_id, payload_json, requested_by)
  VALUES ('settlement_payout', 'seller_settlements', gen_random_uuid()::TEXT, '{}'::jsonb, u_fin)
  RETURNING id INTO v_mc_id;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.maker_checker_approvals SET status = 'approved' WHERE id = v_mc_id;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Maker-checker violation: requester cannot approve or reject own request%',
    'T12a: maker-checker blocks self-approval');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (SELECT status = 'pending' AND approved_by IS NULL FROM public.maker_checker_approvals WHERE id = v_mc_id),
    'T12a-post: maker-checker row stayed pending with NULL approved_by'
  );
  PERFORM pg_temp.set_actor(u_fin2, 'authenticated');
  UPDATE public.maker_checker_approvals SET status = 'approved' WHERE id = v_mc_id;
  PERFORM pg_temp.assert_true(
    (SELECT status = 'approved' AND approved_by = u_fin2 FROM public.maker_checker_approvals WHERE id = v_mc_id),
    'T12b: second finance_manager can approve maker-checker request'
  );
  PERFORM pg_temp.reset_actor();

  -- T13: cart_items NULLS NOT DISTINCT prevents duplicate NULL-batch items (H-26)
  INSERT INTO public.carts (customer_id) VALUES (v_cust_a) RETURNING id INTO v_cart_a;
  INSERT INTO public.cart_items (cart_id, product_id, batch_id, quantity) VALUES (v_cart_a, v_prod_fv, NULL, 1);
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.cart_items (cart_id, product_id, batch_id, quantity) VALUES (v_cart_a, v_prod_fv, NULL, 2);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, '23505', '%uq_cart_items_product_batch%',
    'T13: cart_items blocks duplicate product with NULL batch_id');
  PERFORM pg_temp.assert_true(
    (SELECT COUNT(*) = 1 AND MIN(quantity) = 1 FROM public.cart_items WHERE cart_id = v_cart_a AND product_id = v_prod_fv),
    'T13-post: original cart item quantity unchanged'
  );

  -- T14: Notification update guard (00014) + users.is_active self-unsuspend blocked
  INSERT INTO public.notifications (user_id, title, body) VALUES (u_cust_a, 'Order Update', 'Shipped') RETURNING id INTO v_notif_a;
  IF NOT EXISTS (SELECT 1 FROM public.notifications WHERE id = v_notif_a AND title = 'Order Update') THEN
    RAISE EXCEPTION 'SETUP FAIL [T14]: notification fixture missing.';
  END IF;
  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.notifications SET title = 'Hacked' WHERE id = v_notif_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Users may only update read_at%',
    'T14a: customer blocked from tampering notification title');
  UPDATE public.notifications SET read_at = NOW() WHERE id = v_notif_a;
  PERFORM pg_temp.assert_true(
    (SELECT read_at IS NOT NULL AND title = 'Order Update' FROM public.notifications WHERE id = v_notif_a),
    'T14b: customer can update notification read_at without altering title'
  );
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.users SET is_active = FALSE WHERE id = u_cust_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Only PLAZ administrators or auth sync may modify email, phone, or active status%',
    'T14c: user blocked from mutating own is_active');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (SELECT is_active = TRUE FROM public.users WHERE id = u_cust_a),
    'T14c-post: user is_active remains TRUE after rejection'
  );

  -- ---------------------------------------------------------------------------
  -- TEST GROUP B: DECISION #1 & #2 — FINANCIAL, LEDGER & NEGATIVE SETTLEMENTS
  -- ---------------------------------------------------------------------------
  -- T15: Decision #1 blocks non-zero order discount/subsidy & >100% commission
  SELECT COUNT(*) INTO v_cnt_before FROM public.orders;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.orders (order_number, customer_id, delivery_address_snapshot, items_subtotal_inr, discount_inr, grand_total_inr)
    VALUES ('ORD-PROMO', v_cust_a, '{}'::jsonb, 100, 10, 90);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Promotional discounts and platform subsidies are disabled%',
    'T15a: Decision #1 rejects non-zero orders.discount_inr');
  PERFORM pg_temp.assert_true(
    (SELECT COUNT(*) FROM public.orders) = v_cnt_before
    AND NOT EXISTS (SELECT 1 FROM public.orders WHERE order_number = 'ORD-PROMO'),
    'T15a-post: rejected promotional order was not inserted'
  );

  SELECT COUNT(*) INTO v_cnt_before FROM public.seller_commissions;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.seller_commissions (name, commission_type, value) VALUES ('Bad 150%', 'percentage', 150);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, '23514', '%chk_commissions_pct_bounds%',
    'T15b: commission percentage > 100% rejected');
  PERFORM pg_temp.assert_true(
    (SELECT COUNT(*) FROM public.seller_commissions) = v_cnt_before
    AND NOT EXISTS (SELECT 1 FROM public.seller_commissions WHERE name = 'Bad 150%'),
    'T15b-post: invalid commission rule was not inserted'
  );

  -- T16: Atomic payment capture + balanced journal + idempotent replay (C-12)
  INSERT INTO public.payments (order_id, customer_id, gateway_name, gateway_order_id, amount_inr, currency, status)
  VALUES (v_order_a, v_cust_a, 'razorpay', 'order_rzp_001', 565.00, 'INR', 'initiated')
  RETURNING id INTO v_pay_a;
  IF NOT EXISTS (SELECT 1 FROM public.payments WHERE id = v_pay_a AND status = 'initiated' AND amount_inr = 565.00) THEN
    RAISE EXCEPTION 'SETUP FAIL [T16]: payment fixture missing.';
  END IF;

  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.process_payment_capture('razorpay', 'order_rzp_001', 'pay_bad', 100, 'INR', 'captured');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Amount mismatch: expected 56500 paise, received 100 paise%',
    'T16a: process_payment_capture rejects tampered amount');
  PERFORM pg_temp.assert_true(
    (SELECT status = 'initiated' AND gateway_payment_id IS NULL FROM public.payments WHERE id = v_pay_a),
    'T16a-post: payment remains initiated with NULL gateway_payment_id'
  );

  v_j := public.process_payment_capture('razorpay', 'order_rzp_001', 'pay_rzp_001', 56500, 'INR', 'captured', '{}'::jsonb, 'upi', u_fin);
  PERFORM pg_temp.assert_true((v_j->>'ok')::BOOLEAN = TRUE AND (v_j->>'idempotent')::BOOLEAN = FALSE, 'T16b: valid capture succeeds with balanced journal');
  v_j := public.process_payment_capture('razorpay', 'order_rzp_001', 'pay_rzp_001', 56500, 'INR', 'captured');
  PERFORM pg_temp.assert_true((v_j->>'idempotent')::BOOLEAN = TRUE, 'T16c: duplicate webhook capture replays idempotently');

  -- T17: Partial refund cap & rejected refund block (C-14)
  INSERT INTO public.refunds (payment_id, order_id, amount_inr, reason, status, requested_by, approved_by)
  VALUES (v_pay_a, v_order_a, 300.00, 'Partial damaged item', 'approved', u_sup, u_fin)
  RETURNING id INTO v_ref_a;
  v_j := public.claim_and_record_refund(v_ref_a, 'rfnd_001', TRUE, u_fin2);
  PERFORM pg_temp.assert_true((v_j->>'status') = 'completed', 'T17a: partial refund 300/565 completes');

  SELECT COUNT(*) INTO v_cnt_before FROM public.refunds WHERE payment_id = v_pay_a;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.refunds (payment_id, order_id, amount_inr, reason, status, requested_by, approved_by)
    VALUES (v_pay_a, v_order_a, 300.00, 'Over refund attempt', 'approved', u_sup, u_fin);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Cumulative refund (600.00) exceeds captured payment amount (565.00)%',
    'T17b: cumulative refund 600 > 565 rejected');
  PERFORM pg_temp.assert_true(
    (SELECT COUNT(*) FROM public.refunds WHERE payment_id = v_pay_a) = v_cnt_before
    AND (SELECT COALESCE(SUM(amount_inr), 0) FROM public.refunds WHERE payment_id = v_pay_a AND status = 'completed') = 300.00,
    'T17b-post: no over-refund row inserted and completed refunds remain 300.00'
  );

  INSERT INTO public.refunds (payment_id, order_id, amount_inr, reason, status, requested_by)
  VALUES (v_pay_a, v_order_a, 50.00, 'Rejected claim', 'rejected', u_sup)
  RETURNING id INTO v_ref_b;
  IF NOT EXISTS (SELECT 1 FROM public.refunds WHERE id = v_ref_b AND status = 'rejected') THEN
    RAISE EXCEPTION 'SETUP FAIL [T17c]: rejected refund fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.claim_and_record_refund(v_ref_b, 'rfnd_bad', TRUE, u_fin);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Only approved refunds can be processed (current status: rejected)%',
    'T17c: rejected refund CANNOT be re-processed or debited');
  PERFORM pg_temp.assert_true(
    (SELECT status = 'rejected' AND gateway_refund_id IS NULL FROM public.refunds WHERE id = v_ref_b)
    AND NOT EXISTS (SELECT 1 FROM public.financial_ledger_entries WHERE refund_id = v_ref_b),
    'T17c-post: rejected refund unchanged with zero ledger debit entries'
  );

  -- T18: Decision #2 Negative seller settlement -> AUTO on_hold, NO carry-forward, maker-checker & identity-spoof tests!
  -- Use explicit Asia/Kolkata business date so UTC/IST day boundary (00:00–05:29 IST) cannot sweep delivered_at=NOW() into T18a or T18e.
  v_j := public.generate_seller_settlement(v_sell_a, v_ist_today - 1, v_ist_today - 1, u_fin, 0, 500.00, 'Prior refund clawback');
  v_stl_neg := (v_j->>'settlement_id')::UUID;
  PERFORM pg_temp.assert_true(
    (v_j->>'status') = 'on_hold'
    AND (v_j->>'net_payout_inr')::NUMERIC < 0
    AND (v_j->>'auto_carry_forward')::BOOLEAN = FALSE
    AND (v_j->>'auto_bank_debit')::BOOLEAN = FALSE
    AND EXISTS (SELECT 1 FROM public.seller_settlements WHERE id = v_stl_neg AND status = 'on_hold' AND created_by = u_fin AND net_payout_inr < 0),
    'T18a: negative settlement auto-held (on_hold) with no carry-forward or auto debit'
  );

  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.seller_settlements SET status = 'approved' WHERE id = v_stl_neg;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%cannot enter status approved%',
    'T18b: negative settlement CANNOT be approved for payout');
  PERFORM pg_temp.assert_true(
    (SELECT status = 'on_hold' AND reviewed_by IS NULL FROM public.seller_settlements WHERE id = v_stl_neg),
    'T18b-post: negative settlement remains on_hold with NULL reviewed_by'
  );

  -- Self-review by creator blocked (service/unauthenticated path)
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.resolve_held_settlement(v_stl_neg, 'hold_pending_recovery', 'Need offline cheque', 'Contacted seller for manual bank transfer.', u_fin);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Maker-checker violation: settlement reviewer cannot equal creator%',
    'T18c: settlement creator CANNOT self-review held negative settlement');

  -- Authenticated identity-spoofing test 1: creator (u_fin) supplies second finance user (u_fin2) as p_actor_user_id
  -- auth.uid() MUST win over p_actor_user_id -> still rejected as maker-checker self-review!
  PERFORM pg_temp.set_actor(u_fin, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.resolve_held_settlement(v_stl_neg, 'hold_pending_recovery', 'Spoofed actor attempt', 'Creator attempts to pass second finance user id.', u_fin2);
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Maker-checker violation: settlement reviewer cannot equal creator%',
    'T18c2: authenticated creator CANNOT bypass maker-checker by spoofing p_actor_user_id=userB');
  PERFORM pg_temp.assert_true(
    (SELECT status = 'on_hold' AND reviewed_by IS NULL AND review_decision IS NULL FROM public.seller_settlements WHERE id = v_stl_neg)
    AND NOT EXISTS (SELECT 1 FROM public.audit_logs WHERE entity_table = 'seller_settlements' AND entity_id = v_stl_neg::TEXT AND action = 'NEGATIVE_SETTLEMENT_REVIEWED'),
    'T18c2-post: settlement and audit_logs untouched after spoofed creator attempt'
  );

  -- Authenticated identity-spoofing test 2: finance user B (u_fin2) supplies finance user A (u_fin) as p_actor_user_id
  -- Recorded reviewer & audit actor MUST still be auth.uid() (u_fin2), NEVER spoofed u_fin!
  PERFORM pg_temp.set_actor(u_fin2, 'authenticated');
  v_j := public.resolve_held_settlement(v_stl_neg, 'hold_pending_recovery', 'Manual recovery pending', 'Seller notified for offline settlement transfer; no auto debit.', u_fin);
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (v_j->>'status') = 'on_hold'
    AND (v_j->>'reviewed_by')::UUID = u_fin2
    AND (SELECT reviewed_by = u_fin2 AND status = 'on_hold' AND resolved_at IS NULL FROM public.seller_settlements WHERE id = v_stl_neg)
    AND EXISTS (
      SELECT 1 FROM public.audit_logs
       WHERE entity_table = 'seller_settlements' AND entity_id = v_stl_neg::TEXT
         AND action = 'NEGATIVE_SETTLEMENT_REVIEWED' AND actor_user_id = u_fin2
    ),
    'T18d: resolve_held_settlement ignores spoofed p_actor_user_id, records auth.uid() (user B), and keeps balance on_hold'
  );

  -- Next period starts cleanly at 0 AND prior unresolved negative balance remains historically visible!
  v_j := public.generate_seller_settlement(v_sell_a, v_ist_today + 1, v_ist_today + 1, u_fin, 0, 0, 'Next clean period');
  v_stl_next := (v_j->>'settlement_id')::UUID;
  PERFORM pg_temp.assert_true(
    (v_j->>'net_payout_inr')::NUMERIC = 0
    AND (v_j->>'status') = 'draft'
    AND EXISTS (
      SELECT 1 FROM public.seller_settlements
       WHERE id = v_stl_neg AND status = 'on_hold' AND net_payout_inr < 0 AND resolved_at IS NULL AND reviewed_by = u_fin2
    ),
    'T18e: next settlement period starts clean at 0 (no carry-forward) while prior negative settlement remains historically visible on_hold'
  );

  -- T19: ON DELETE RESTRICT protects order_items & ledger history (C-11, H-17)
  IF NOT EXISTS (SELECT 1 FROM public.orders WHERE id = v_order_a) THEN
    RAISE EXCEPTION 'SETUP FAIL [T19]: order fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    DELETE FROM public.orders WHERE id = v_order_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, '23503', '%violates foreign key constraint%',
    'T19: ON DELETE RESTRICT prevents deleting order with items/ledger');
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.orders WHERE id = v_order_a)
    AND EXISTS (SELECT 1 FROM public.order_items WHERE id = v_oi_a),
    'T19-post: order and order_items still exist after rejected DELETE'
  );

  -- ---------------------------------------------------------------------------
  -- TEST GROUP C: DECISION #3 — PRODUCT BADGE VERIFICATION
  -- ---------------------------------------------------------------------------
  -- T20a: Fruits & Vegetables passes PLAZ_LAB_VERIFIED WITHOUT FSSAI!
  INSERT INTO public.awarded_verification_badges (badge_id, seller_id, product_id, lab_report_id, status, awarded_by, expires_at)
  VALUES (v_badge_lab, v_sell_a, v_prod_fv, v_lab_fv, 'approved', u_rev, NOW() + interval '60 days')
  RETURNING id INTO v_award_fv_lab;
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.public_product_badges WHERE id = v_award_fv_lab),
    'T20a: Fruits & Vegetables earns PLAZ_LAB_VERIFIED without FSSAI and appears publicly'
  );

  -- T20b: Dairy FAILS PLAZ_LAB_VERIFIED without FSSAI regulatory doc!
  IF NOT EXISTS (SELECT 1 FROM public.products p JOIN public.product_categories c ON c.id = p.category_id WHERE p.id = v_prod_dairy AND c.requires_fssai = TRUE)
     OR NOT EXISTS (SELECT 1 FROM public.lab_reports WHERE id = v_lab_dairy AND status = 'approved' AND scan_status = 'clean' AND product_id = v_prod_dairy) THEN
    RAISE EXCEPTION 'SETUP FAIL [T20b]: dairy product or lab report fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.awarded_verification_badges (badge_id, seller_id, product_id, lab_report_id, status, awarded_by, expires_at)
    VALUES (v_badge_lab, v_sell_a, v_prod_dairy, v_lab_dairy, 'approved', u_rev, NOW() + interval '60 days');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%requires an approved, clean, unexpired regulatory document for this category%',
    'T20b: Dairy requires FSSAI regulatory doc for PLAZ_LAB_VERIFIED');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.awarded_verification_badges WHERE product_id = v_prod_dairy AND badge_id = v_badge_lab),
    'T20b-post: no lab badge awarded to Dairy without FSSAI'
  );

  -- T20c: Lab report ALONE CANNOT earn PLAZ_ORGANIC_VERIFIED!
  IF NOT EXISTS (SELECT 1 FROM public.lab_reports WHERE id = v_lab_fv AND status = 'approved' AND scan_status = 'clean' AND product_id = v_prod_fv) THEN
    RAISE EXCEPTION 'SETUP FAIL [T20c]: F&V lab report fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.awarded_verification_badges (badge_id, seller_id, product_id, lab_report_id, status, awarded_by, expires_at)
    VALUES (v_badge_org, v_sell_a, v_prod_fv, v_lab_fv, 'approved', u_rev, NOW() + interval '60 days');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%requires a valid approved organic_certificate%lab report alone cannot establish organic status%',
    'T20c: lab report ALONE rejected for PLAZ_ORGANIC_VERIFIED');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.awarded_verification_badges WHERE product_id = v_prod_fv AND badge_id = v_badge_org),
    'T20c-post: no organic badge awarded from lab report alone'
  );

  -- T20d: Fruits & Vegetables passes PLAZ_ORGANIC_VERIFIED with valid organic_certificate!
  INSERT INTO public.awarded_verification_badges (badge_id, seller_id, product_id, seller_document_id, status, awarded_by, expires_at)
  VALUES (v_badge_org, v_sell_a, v_prod_fv, v_doc_org, 'approved', u_rev, NOW() + interval '60 days')
  RETURNING id INTO v_award_fv_org;
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.public_product_badges WHERE id = v_award_fv_org),
    'T20d: Fruits & Vegetables earns separate PLAZ_ORGANIC_VERIFIED with valid organic_certificate'
  );

  -- T20e: Product A lab report REJECTED on Product B (dairy) badge
  IF NOT EXISTS (SELECT 1 FROM public.seller_documents WHERE id = v_doc_fssai AND status = 'approved' AND scan_status = 'clean')
     OR NOT EXISTS (SELECT 1 FROM public.lab_reports WHERE id = v_lab_fv AND product_id = v_prod_fv) THEN
    RAISE EXCEPTION 'SETUP FAIL [T20e]: FSSAI doc or F&V lab fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    INSERT INTO public.awarded_verification_badges (badge_id, seller_id, product_id, seller_document_id, lab_report_id, status, awarded_by, expires_at)
    VALUES (v_badge_lab, v_sell_a, v_prod_dairy, v_doc_fssai, v_lab_fv, 'approved', u_rev, NOW() + interval '60 days');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%requires an approved, clean, unexpired product-specific lab report%',
    'T20e: mismatched product_id lab report rejected on badge award');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.awarded_verification_badges WHERE product_id = v_prod_dairy AND badge_id = v_badge_lab),
    'T20e-post: no lab badge awarded to Dairy with mismatched product lab report'
  );

  -- T20f: Revoking underlying lab report IMMEDIATELY revokes public badge!
  UPDATE public.lab_reports SET status = 'revoked' WHERE id = v_lab_fv;
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.public_product_badges WHERE id = v_award_fv_lab),
    'T20f: revoking underlying lab report immediately removes badge from public_product_badges'
  );

  -- T20g: Badge application more_info_required requires mandatory reason + allows seller resubmission
  PERFORM pg_temp.set_actor(u_sell_a, 'authenticated');
  INSERT INTO public.product_tag_applications (product_id, seller_id, requested_tag, badge_id, lab_report_ids)
  VALUES (v_prod_fv, v_sell_a, 'base', v_badge_lab, ARRAY[v_lab_fv])
  RETURNING id INTO v_tag_app;
  PERFORM pg_temp.reset_actor();

  IF NOT EXISTS (SELECT 1 FROM public.product_tag_applications WHERE id = v_tag_app AND review_status = 'pending') THEN
    RAISE EXCEPTION 'SETUP FAIL [T20g]: badge application fixture missing.';
  END IF;
  PERFORM pg_temp.set_actor(u_rev, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.product_tag_applications SET review_status = 'more_info_required' WHERE id = v_tag_app;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Reviewer reason (min 5 chars) is mandatory for more_info_required%',
    'T20g: more_info_required requires review_reason & requested_documents_note');
  PERFORM pg_temp.assert_true(
    (SELECT review_status = 'pending' AND review_reason IS NULL FROM public.product_tag_applications WHERE id = v_tag_app),
    'T20g-post: badge application stayed pending with NULL review_reason'
  );
  UPDATE public.product_tag_applications
     SET review_status = 'more_info_required', review_reason = 'Lab report missing batch number', requested_documents_note = 'Upload updated batch-linked lab report'
   WHERE id = v_tag_app;
  PERFORM pg_temp.reset_actor();

  PERFORM pg_temp.set_actor(u_sell_a, 'authenticated');
  UPDATE public.product_tag_applications SET applicant_notes = 'Uploaded revised report' WHERE id = v_tag_app;
  PERFORM pg_temp.assert_true(
    (SELECT review_status = 'pending' AND resubmission_count = 1 FROM public.product_tag_applications WHERE id = v_tag_app),
    'T20h: seller resubmits after more_info_required and counter increments'
  );
  PERFORM pg_temp.reset_actor();

  -- T20i: Verify seeded category & badge configuration matches founder decisions
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.product_categories WHERE slug = 'fruits-and-vegetables' AND requires_fssai = FALSE AND requires_cold_chain = FALSE)
    AND EXISTS (SELECT 1 FROM public.product_categories WHERE slug = 'dairy' AND requires_fssai = TRUE AND requires_cold_chain = TRUE)
    AND EXISTS (SELECT 1 FROM public.product_categories WHERE slug = 'meat' AND requires_fssai = TRUE AND requires_cold_chain = TRUE)
    AND EXISTS (SELECT 1 FROM public.verification_badges WHERE code = 'PLAZ_LAB_VERIFIED' AND regulatory_only_if_fssai_category = TRUE AND requires_lab_report = TRUE AND requires_organic_certificate = FALSE)
    AND EXISTS (SELECT 1 FROM public.verification_badges WHERE code = 'PLAZ_ORGANIC_VERIFIED' AND requires_organic_certificate = TRUE AND requires_lab_report = FALSE AND requires_regulatory_document = FALSE),
    'T20i: seeded category cold-chain/FSSAI defaults and strict Lab vs Organic badge flags verified'
  );

  -- ---------------------------------------------------------------------------
  -- TEST GROUP D: OFFERS, RECOVERY, LEGAL ERASURE & BACKGROUND JOBS
  -- ---------------------------------------------------------------------------
  INSERT INTO public.seller_product_offers (
    seller_id, product_id, fulfilment_date, order_opens_at, customer_order_deadline,
    seller_acceptance_deadline, total_capacity_base, status
  ) VALUES (
    v_sell_a, v_prod_fv, CURRENT_DATE + 2, NOW() - interval '1 hour', NOW() + interval '4 hours',
    NOW() + interval '5 hours', 5.000, 'open'
  ) RETURNING id INTO v_offer_a;

  INSERT INTO public.offer_pack_variants (offer_id, label, pack_size_base, price_inr, min_order_qty, max_order_qty)
  VALUES (v_offer_a, '1kg pack', 1.000, 120.00, 1, 10)
  RETURNING id INTO v_var_a;

  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  v_j := public.reserve_offer_capacity(v_offer_a, v_var_a, 2, 'idem-test-0001', 15);
  v_res_a := (v_j->>'reservation_id')::UUID;
  PERFORM pg_temp.assert_true((v_j->>'ok')::BOOLEAN = TRUE, 'T21a: reserve_offer_capacity reserves 2kg');

  v_j := public.reserve_offer_capacity(v_offer_a, v_var_a, 2, 'idem-test-0001', 15);
  PERFORM pg_temp.assert_true((v_j->>'idempotent')::BOOLEAN = TRUE, 'T21b: duplicate idempotency key replays safely');

  v_j := public.reserve_offer_capacity(v_offer_a, v_var_a, 4, 'idem-test-0002', 15);
  PERFORM pg_temp.assert_true((v_j->>'ok')::BOOLEAN = FALSE AND (v_j->>'reason') = 'insufficient_capacity', 'T21c: oversell prevented cleanly');
  PERFORM pg_temp.reset_actor();

  -- Late payment after expiry persists exception_oversold (NOT rolled back!)
  INSERT INTO public.offer_capacity_reservations (offer_id, variant_id, customer_id, idempotency_key, units_requested, capacity_base_reserved, status, expires_at)
  VALUES (v_offer_a, v_var_a, v_cust_a, 'idem-late-0001', 1, 1.000, 'reserved', NOW() - interval '5 minutes')
  RETURNING id INTO v_res_exp;
  UPDATE public.seller_product_offers SET reserved_capacity_base = reserved_capacity_base + 1.000 WHERE id = v_offer_a;

  v_j := public.confirm_offer_reservation(v_res_exp, v_order_a);
  PERFORM pg_temp.assert_true(
    (v_j->>'exception_oversold')::BOOLEAN = TRUE
    AND (SELECT status = 'exception_oversold' FROM public.offer_capacity_reservations WHERE id = v_res_exp),
    'T21d: late payment after expiry persists exception_oversold status'
  );

  -- Offer DELETE blocked
  IF NOT EXISTS (SELECT 1 FROM public.seller_product_offers WHERE id = v_offer_a) THEN
    RAISE EXCEPTION 'SETUP FAIL [T21e]: offer fixture missing.';
  END IF;
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    DELETE FROM public.seller_product_offers WHERE id = v_offer_a;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%seller_product_offers cannot be deleted%',
    'T21e: seller_product_offers hard DELETE blocked');
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.seller_product_offers WHERE id = v_offer_a),
    'T21e-post: offer still exists after rejected DELETE'
  );

  -- Legal restriction lock blocks non-super_admin clearing hold
  PERFORM public.legal_restrict_evidence('seller_documents', v_doc_fssai, 'Court hold order 12345', 'COURT-2026-1');
  IF NOT EXISTS (SELECT 1 FROM public.seller_documents WHERE id = v_doc_fssai AND legal_restriction_status = 'restricted') THEN
    RAISE EXCEPTION 'SETUP FAIL [T22a]: seller_document restricted fixture missing.';
  END IF;
  PERFORM pg_temp.set_actor(u_admin, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    UPDATE public.seller_documents SET legal_restriction_status = 'none' WHERE id = v_doc_fssai;
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Only super_admin or legal backend service may alter legal_restriction_status%',
    'T22a: admin CANNOT clear legal_restriction_status directly');
  PERFORM pg_temp.assert_true(
    (SELECT legal_restriction_status = 'restricted' FROM public.seller_documents WHERE id = v_doc_fssai),
    'T22a-post: seller_document remains restricted after rejected update'
  );

  -- Legal erasure clears lab_reports PII & queues deduped job
  v_j := public.legal_erase_evidence_pii('lab_reports', v_lab_dairy, 'COURT-ERASE-9', 'DPDP erasure order approved by legal');
  PERFORM pg_temp.assert_true(
    (v_j->>'db_pii_erased')::BOOLEAN = TRUE
    AND (SELECT lab_name = '[ERASED]' AND report_number = '[ERASED]' FROM public.lab_reports WHERE id = v_lab_dairy),
    'T22b: legal erasure wipes lab_reports lab_name/report_number and queues job'
  );

  -- claim_background_jobs reclaims expired running lease
  INSERT INTO public.background_jobs (job_type, dedup_key, status, attempts, lease_expires_at, scheduled_for)
  VALUES ('storage_legal_erase', 'stale-lease-test', 'running', 1, NOW() - interval '1 minute', NOW() - interval '10 minutes')
  RETURNING id INTO v_job1;
  SELECT id INTO v_job2 FROM public.claim_background_jobs('storage_legal_erase', 5, 'worker-test', 300) WHERE id = v_job1;
  PERFORM pg_temp.assert_true(v_job2 = v_job1, 'T22c: claim_background_jobs reclaims expired running lease');

  -- ---------------------------------------------------------------------------
  -- TEST GROUP E (00025 / M-01): LEGAL HOLD & RESTORE PARITY (ALL 7 TABLES)
  -- ---------------------------------------------------------------------------
  v_img_a := gen_random_uuid();
  INSERT INTO public.product_images (
    id, product_id, storage_path, staging_bucket, staging_path,
    published_bucket, published_path, mime_type, file_size_bytes,
    scan_status, review_status, uploaded_by, published_at
  ) VALUES (
    v_img_a, v_prod_fv,
    v_sell_a::TEXT || '/' || v_prod_fv::TEXT || '/' || v_img_a::TEXT || '.jpg',
    'product-media-staging',
    v_sell_a::TEXT || '/' || v_prod_fv::TEXT || '/' || v_img_a::TEXT || '.jpg',
    'product-images',
    v_sell_a::TEXT || '/' || v_prod_fv::TEXT || '/' || v_img_a::TEXT || '.jpg',
    'image/jpeg', 12000, 'clean', 'approved', u_sell_a, NOW()
  );

  v_oe_a := gen_random_uuid();
  INSERT INTO public.order_evidence (
    id, order_id, stage, bucket_name, storage_path,
    mime_type, file_size_bytes, scan_status, customer_visible, uploaded_by
  ) VALUES (
    v_oe_a, v_order_a, 'packing', 'order-evidence',
    v_order_a::TEXT || '/packing/' || v_oe_a::TEXT || '.jpg',
    'image/jpeg', 12000, 'clean', TRUE, u_sell_a
  );

  v_smedia_a := gen_random_uuid();
  INSERT INTO public.seller_media (
    id, seller_id, facility_id, category, bucket_name, storage_path,
    mime_type, file_size_bytes, scan_status, review_status, uploaded_by
  ) VALUES (
    v_smedia_a, v_sell_a, v_fac_a, 'farm', 'seller-media',
    v_sell_a::TEXT || '/farm/' || v_smedia_a::TEXT || '.jpg',
    'image/jpeg', 15000, 'clean', 'approved', u_sell_a
  );

  INSERT INTO public.quality_inspections (
    target_type, seller_id, facility_id, verification_category, inspector_id, result, expires_at
  ) VALUES (
    'seller_facility', v_sell_a, v_fac_a, 'plaz_hygiene_process', u_insp, 'passed', NOW() + interval '90 days'
  ) RETURNING id INTO v_insp_a;

  v_disc_a := gen_random_uuid();
  INSERT INTO public.customer_disclosures (
    id, source_table, source_id, source_scope, seller_id, facility_id,
    display_title, document_type, scope_disclaimer,
    disclosure_bucket, disclosure_path, mime_type, file_size_bytes,
    scan_status, redaction_confirmed, status, approved_by, published_at
  ) VALUES (
    v_disc_a, 'seller_documents', v_doc_org, 'organic_cert_scope', v_sell_a, v_fac_a,
    'Organic Cert Disclosure', 'organic_certificate', 'Covers Green Acre Farm only.',
    'verification-documents', v_sell_a::TEXT || '/disclosures/' || v_disc_a::TEXT || '.pdf',
    'application/pdf', 2048, 'clean', TRUE, 'published', u_rev, NOW()
  );

  -- T24a: non-super_admin cannot invoke legal_restrict_evidence or legal_restore_evidence
  PERFORM pg_temp.set_actor(u_admin, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.legal_restrict_evidence('product_images', v_img_a, 'Unauthorized hold attempt', 'ORD-NO-1');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Only super_admin or legal backend service may restrict evidence%',
    'T24a: admin blocked from calling legal_restrict_evidence on product_images');
  PERFORM pg_temp.reset_actor();

  -- T24b: super_admin restricts product_images -> review_status=revoked & hidden from public read
  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  PERFORM pg_temp.assert_true(
    EXISTS (SELECT 1 FROM public.product_images WHERE id = v_img_a),
    'T24b-pre: customer can read approved clean unrestricted product image'
  );
  PERFORM pg_temp.reset_actor();

  PERFORM pg_temp.set_actor(u_super, 'authenticated');
  v_j := public.legal_restrict_evidence('product_images', v_img_a, 'Legal dispute hold on product photo', 'COURT-IMG-1');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (v_j->>'restricted')::BOOLEAN = TRUE
    AND (SELECT legal_restriction_status = 'restricted' AND review_status = 'revoked' FROM public.product_images WHERE id = v_img_a),
    'T24b: legal_restrict_evidence restricts product_images and revokes review_status'
  );
  PERFORM pg_temp.set_actor(u_cust_a, 'authenticated');
  PERFORM pg_temp.assert_true(
    NOT EXISTS (SELECT 1 FROM public.product_images WHERE id = v_img_a),
    'T24b-post: restricted product_images row hidden from customer via product_images_read'
  );
  PERFORM pg_temp.reset_actor();

  -- T24c: super_admin restricts order_evidence -> customer_visible=FALSE
  PERFORM pg_temp.set_actor(u_super, 'authenticated');
  v_j := public.legal_restrict_evidence('order_evidence', v_oe_a, 'Legal dispute hold on packing photo', 'COURT-OE-1');
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (v_j->>'restricted')::BOOLEAN = TRUE
    AND (SELECT legal_restriction_status = 'restricted' AND customer_visible = FALSE FROM public.order_evidence WHERE id = v_oe_a),
    'T24c: legal_restrict_evidence restricts order_evidence and clears customer_visible'
  );

  -- T24d: restrict remaining disclosure/source tables (seller_media, quality_inspections, customer_disclosures)
  PERFORM pg_temp.set_actor(u_super, 'authenticated');
  PERFORM pg_temp.assert_true(
    (public.legal_restrict_evidence('seller_media', v_smedia_a, 'Legal hold on farm photograph', 'COURT-SM-1')->>'restricted')::BOOLEAN = TRUE
    AND (public.legal_restrict_evidence('quality_inspections', v_insp_a, 'Legal hold on inspection record', 'COURT-QI-1')->>'restricted')::BOOLEAN = TRUE
    AND (public.legal_restrict_evidence('customer_disclosures', v_disc_a, 'Legal hold on disclosure copy', 'COURT-CD-1')->>'restricted')::BOOLEAN = TRUE,
    'T24d: legal_restrict_evidence covers seller_media, quality_inspections, and customer_disclosures'
  );
  PERFORM pg_temp.reset_actor();
  PERFORM pg_temp.assert_true(
    (SELECT status = 'revoked' AND legal_restriction_status = 'restricted' FROM public.customer_disclosures WHERE id = v_disc_a)
    AND (SELECT legal_restriction_status = 'restricted' FROM public.seller_media WHERE id = v_smedia_a)
    AND (SELECT legal_restriction_status = 'restricted' FROM public.quality_inspections WHERE id = v_insp_a),
    'T24d-post: published customer_disclosures atomically transitioned to revoked+restricted (chk_disclosure_publish_gate safe)'
  );

  -- T24e: legal_restore_evidence rejects customer_disclosures; restores product_images & order_evidence fail-closed!
  PERFORM pg_temp.set_actor(u_super, 'authenticated');
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.legal_restore_evidence('customer_disclosures', v_disc_a, 'Should reject direct disclosure restore');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Unsupported table: customer_disclosures%',
    'T24e-1: legal_restore_evidence keeps customer_disclosures excluded');

  v_j := public.legal_restore_evidence('product_images', v_img_a, 'Court hold lifted after review');
  PERFORM pg_temp.assert_true(
    (v_j->>'restored')::BOOLEAN = TRUE
    AND (SELECT legal_restriction_status = 'none' AND review_status = 'revoked' FROM public.product_images WHERE id = v_img_a),
    'T24e-2: legal_restore_evidence restores product_images hold without auto-re-approving'
  );
  v_j := public.legal_restore_evidence('order_evidence', v_oe_a, 'Court hold lifted after review');
  PERFORM pg_temp.assert_true(
    (v_j->>'restored')::BOOLEAN = TRUE
    AND (SELECT legal_restriction_status = 'none' AND customer_visible = FALSE FROM public.order_evidence WHERE id = v_oe_a),
    'T24e-3: legal_restore_evidence restores order_evidence hold without auto-exposing'
  );
  PERFORM pg_temp.reset_actor();

  -- T24f: erased_legal_order CANNOT be re-restricted or restored!
  PERFORM pg_temp.set_actor(u_super, 'authenticated');
  PERFORM pg_temp.assert_true(
    (public.legal_restrict_evidence('lab_reports', v_lab_dairy, 'Attempt overwrite erased report', 'COURT-NO-2')->>'restricted')::BOOLEAN = FALSE
    AND (public.legal_restore_evidence('lab_reports', v_lab_dairy, 'Attempt restore erased report')->>'restored')::BOOLEAN = FALSE
    AND (SELECT legal_restriction_status = 'erased_legal_order' FROM public.lab_reports WHERE id = v_lab_dairy),
    'T24f: erased_legal_order cannot be overwritten by restrict or restore'
  );
  -- T24g: unknown table rejected
  v_err_state := NULL; v_err_msg := NULL;
  BEGIN
    PERFORM public.legal_restrict_evidence('orders', v_order_a, 'Unsupported table check', 'COURT-BAD');
  EXCEPTION WHEN OTHERS THEN v_err_state := SQLSTATE; v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Unsupported table: orders%',
    'T24g: legal_restrict_evidence rejects unsupported table name');
  PERFORM pg_temp.reset_actor();
END;
$$;

-- Check deferred double-entry balance trigger rejects unbalanced journal (run in sub-tx check via SAVEPOINT)
SAVEPOINT sp_unbalanced;
INSERT INTO public.financial_ledger_entries (
  journal_id, idempotency_key, entry_type, direction, account_scope, amount_inr, currency, description
) VALUES (
  '99999999-0000-4000-8000-000000000001', 'unbal-1', 'adjustment', 'debit', 'platform_revenue', 100.00, 'INR', 'Unbalanced test'
);
DO $$
DECLARE v_err_state TEXT := NULL; v_err_msg TEXT := NULL;
BEGIN
  BEGIN
    SET CONSTRAINTS trg_ledger_journal_balanced IMMEDIATE;
  EXCEPTION WHEN OTHERS THEN
    v_err_state := SQLSTATE;
    v_err_msg := SQLERRM;
  END;
  PERFORM pg_temp.assert_error(v_err_state, v_err_msg, 'P0001', '%Unbalanced ledger journal%',
    'T23: deferred double-entry trigger rejects unbalanced journal');
END;
$$;
ROLLBACK TO SAVEPOINT sp_unbalanced;

ROLLBACK;

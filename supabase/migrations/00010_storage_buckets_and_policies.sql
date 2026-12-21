-- =============================================================================
-- PLAZ Migration 00010: Supabase Storage Buckets & Object RLS Policies
-- Private buckets for KYC, lab reports, inspections & POD. Public read only
-- for approved product media.
-- =============================================================================

INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES
  ('seller-kyc-docs', 'seller-kyc-docs', FALSE, 10485760, ARRAY['application/pdf', 'image/jpeg', 'image/png', 'image/webp']),
  ('lab-reports', 'lab-reports', FALSE, 15728640, ARRAY['application/pdf', 'image/jpeg', 'image/png']),
  ('inspection-evidence', 'inspection-evidence', FALSE, 15728640, ARRAY['image/jpeg', 'image/png', 'image/webp', 'application/pdf']),
  ('proof-of-delivery', 'proof-of-delivery', FALSE, 10485760, ARRAY['image/jpeg', 'image/png', 'image/webp']),
  ('product-images', 'product-images', TRUE, 5242880, ARRAY['image/jpeg', 'image/png', 'image/webp'])
ON CONFLICT (id) DO NOTHING;

-- Object convention: <owner_seller_id_or_partner_id>/<filename>

-- seller-kyc-docs (private)
CREATE POLICY storage_kyc_owner_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'seller-kyc-docs'
    AND (storage.foldername(name))[1] = public.current_seller_id()::TEXT
  );
CREATE POLICY storage_kyc_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'seller-kyc-docs'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin')
      OR public.has_role('admin')
      OR public.has_role('quality_inspector')
    )
  );

-- lab-reports (private)
CREATE POLICY storage_lab_owner_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'lab-reports'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_lab_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'lab-reports'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.has_role('super_admin')
      OR public.has_role('admin')
      OR public.has_role('quality_inspector')
    )
  );

-- inspection-evidence (private)
CREATE POLICY storage_inspection_write ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'inspection-evidence'
    AND (public.has_role('super_admin') OR public.has_role('admin') OR public.has_role('quality_inspector'))
  );
CREATE POLICY storage_inspection_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'inspection-evidence'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );

-- proof-of-delivery (private)
CREATE POLICY storage_pod_upload ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'proof-of-delivery'
    AND (
      (storage.foldername(name))[1] = public.current_delivery_partner_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_pod_read ON storage.objects
  FOR SELECT USING (
    bucket_id = 'proof-of-delivery'
    AND (
      (storage.foldername(name))[1] = public.current_delivery_partner_id()::TEXT
      OR public.is_admin()
    )
  );

-- product-images (public read, owner/admin write)
CREATE POLICY storage_product_images_public_read ON storage.objects
  FOR SELECT USING (bucket_id = 'product-images');
CREATE POLICY storage_product_images_owner_write ON storage.objects
  FOR INSERT WITH CHECK (
    bucket_id = 'product-images'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );
CREATE POLICY storage_product_images_owner_delete ON storage.objects
  FOR DELETE USING (
    bucket_id = 'product-images'
    AND (
      (storage.foldername(name))[1] = public.current_seller_id()::TEXT
      OR public.is_admin()
    )
  );

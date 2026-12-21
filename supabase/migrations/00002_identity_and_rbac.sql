-- =============================================================================
-- PLAZ Migration 00002: Identity, RBAC, Customers, Sellers & KYC
-- Tables: users, user_roles, customers, customer_addresses, sellers,
--         seller_documents, seller_verifications
-- =============================================================================

-- Public profile mirror of auth.users
CREATE TABLE public.users (
  id UUID PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  email CITEXT UNIQUE NOT NULL,
  phone TEXT UNIQUE,
  full_name TEXT NOT NULL DEFAULT '',
  avatar_url TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.user_roles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
  role public.plaz_role NOT NULL,
  assigned_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (user_id, role)
);

CREATE INDEX idx_user_roles_user_id ON public.user_roles(user_id);
CREATE INDEX idx_user_roles_role ON public.user_roles(role);

CREATE TABLE public.customers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  status public.account_status NOT NULL DEFAULT 'active',
  default_city TEXT,
  default_state TEXT,
  marketing_opt_in BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE TABLE public.customer_addresses (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id UUID NOT NULL REFERENCES public.customers(id) ON DELETE CASCADE,
  label TEXT NOT NULL DEFAULT 'Home',
  recipient_name TEXT NOT NULL,
  recipient_phone TEXT NOT NULL,
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  landmark TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  country_code TEXT NOT NULL DEFAULT 'IN',
  location GEOGRAPHY(POINT, 4326),
  is_default BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_customer_addresses_customer ON public.customer_addresses(customer_id);
CREATE INDEX idx_customer_addresses_location ON public.customer_addresses USING GIST(location);

CREATE TABLE public.sellers (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  business_name TEXT NOT NULL,
  legal_entity_name TEXT,
  slug TEXT NOT NULL UNIQUE,
  description TEXT,
  status public.account_status NOT NULL DEFAULT 'pending',
  fssai_license_number TEXT CHECK (fssai_license_number IS NULL OR fssai_license_number ~ '^\d{14}$'),
  fssai_expires_at DATE,
  gstin TEXT CHECK (gstin IS NULL OR gstin ~ '^[0-9A-Z]{15}$'),
  business_phone TEXT NOT NULL,
  business_email CITEXT NOT NULL,
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  location GEOGRAPHY(POINT, 4326),
  -- Payout bank account metadata stored as tokenized/masked refs (full encrypted vault handled server-side)
  payout_account_last4 TEXT,
  payout_ifsc TEXT,
  payout_verified BOOLEAN NOT NULL DEFAULT FALSE,
  approved_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  approved_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_sellers_status ON public.sellers(status);
CREATE INDEX idx_sellers_city_state ON public.sellers(city, state);
CREATE INDEX idx_sellers_location ON public.sellers USING GIST(location);

CREATE TABLE public.seller_documents (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  document_type TEXT NOT NULL, -- e.g. 'fssai_license', 'gst_certificate', 'pan', 'id_proof', 'facility_license'
  document_number TEXT,
  storage_path TEXT NOT NULL, -- private Supabase Storage bucket path
  mime_type TEXT NOT NULL,
  file_size_bytes BIGINT NOT NULL CHECK (file_size_bytes > 0),
  issued_at DATE,
  expires_at DATE,
  status public.verification_status NOT NULL DEFAULT 'pending',
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  reviewed_at TIMESTAMPTZ,
  rejection_reason TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_seller_documents_seller ON public.seller_documents(seller_id);
CREATE INDEX idx_seller_documents_status ON public.seller_documents(status);
CREATE INDEX idx_seller_documents_expires ON public.seller_documents(expires_at) WHERE expires_at IS NOT NULL;

CREATE TABLE public.seller_verifications (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE CASCADE,
  category public.verification_category NOT NULL,
  status public.verification_status NOT NULL DEFAULT 'pending',
  assigned_inspector_id UUID REFERENCES public.users(id) ON DELETE SET NULL,
  summary_notes TEXT,
  verified_at TIMESTAMPTZ,
  expires_at TIMESTAMPTZ,
  reviewed_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_seller_verifications_seller ON public.seller_verifications(seller_id);
CREATE INDEX idx_seller_verifications_status ON public.seller_verifications(status);

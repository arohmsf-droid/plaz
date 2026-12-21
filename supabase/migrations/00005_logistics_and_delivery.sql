-- =============================================================================
-- PLAZ Migration 00005: Collection Hubs, Logistics Engine & Delivery Partners
-- Tables: collection_hubs, hub_inventory, delivery_partners,
--         logistics_rate_rules, logistics_shipments, delivery_assignments
-- =============================================================================

CREATE TABLE public.collection_hubs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  code TEXT NOT NULL UNIQUE,
  name TEXT NOT NULL,
  hub_type public.hub_type NOT NULL DEFAULT 'hybrid',
  address_line_1 TEXT NOT NULL,
  address_line_2 TEXT,
  city TEXT NOT NULL,
  state TEXT NOT NULL,
  postal_code TEXT NOT NULL CHECK (postal_code ~ '^\d{6}$'),
  location GEOGRAPHY(POINT, 4326) NOT NULL,
  has_cold_storage BOOLEAN NOT NULL DEFAULT FALSE,
  capacity_kg NUMERIC(12, 2) NOT NULL DEFAULT 1000 CHECK (capacity_kg > 0),
  operating_hours_json JSONB NOT NULL DEFAULT '{}'::jsonb,
  contact_phone TEXT,
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_collection_hubs_city_state ON public.collection_hubs(city, state);
CREATE INDEX idx_collection_hubs_location ON public.collection_hubs USING GIST(location);

CREATE TABLE public.hub_inventory (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  hub_id UUID NOT NULL REFERENCES public.collection_hubs(id) ON DELETE CASCADE,
  order_item_id UUID NOT NULL REFERENCES public.order_items(id) ON DELETE CASCADE,
  product_id UUID NOT NULL REFERENCES public.products(id) ON DELETE RESTRICT,
  batch_id UUID REFERENCES public.product_batches(id) ON DELETE SET NULL,
  quantity INTEGER NOT NULL CHECK (quantity >= 0),
  condition_status TEXT NOT NULL DEFAULT 'received'
    CHECK (condition_status IN ('received', 'passed_inspection', 'damaged', 'quarantined', 'dispatched')),
  received_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  received_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  dispatched_at TIMESTAMPTZ,
  notes TEXT,
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_hub_inventory_hub ON public.hub_inventory(hub_id);
CREATE INDEX idx_hub_inventory_condition ON public.hub_inventory(condition_status);

CREATE TABLE public.delivery_partners (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id UUID NOT NULL UNIQUE REFERENCES public.users(id) ON DELETE CASCADE,
  partner_code TEXT NOT NULL UNIQUE,
  home_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  vehicle_type TEXT NOT NULL, -- e.g. 'bike', 'ev_van', 'refrigerated_van', 'truck'
  vehicle_registration TEXT,
  has_cold_box BOOLEAN NOT NULL DEFAULT FALSE,
  status public.account_status NOT NULL DEFAULT 'pending',
  is_available BOOLEAN NOT NULL DEFAULT FALSE,
  last_location GEOGRAPHY(POINT, 4326),
  last_location_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_delivery_partners_hub ON public.delivery_partners(home_hub_id);
CREATE INDEX idx_delivery_partners_location ON public.delivery_partners USING GIST(last_location);

-- Configurable logistics pricing engine (zero hardcoded prices)
CREATE TABLE public.logistics_rate_rules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  scope public.delivery_scope NOT NULL,
  category_id UUID REFERENCES public.product_categories(id) ON DELETE SET NULL,
  base_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (base_fee_inr >= 0),
  per_kg_rate_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (per_kg_rate_inr >= 0),
  per_km_rate_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (per_km_rate_inr >= 0),
  volumetric_divisor NUMERIC(10, 2) NOT NULL DEFAULT 5000 CHECK (volumetric_divisor > 0),
  hub_handling_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (hub_handling_fee_inr >= 0),
  last_mile_base_fee_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (last_mile_base_fee_inr >= 0),
  cold_chain_surcharge_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (cold_chain_surcharge_inr >= 0),
  plaz_subsidy_ratio NUMERIC(5, 4) NOT NULL DEFAULT 0 CHECK (plaz_subsidy_ratio BETWEEN 0 AND 1),
  seller_share_ratio NUMERIC(5, 4) NOT NULL DEFAULT 0 CHECK (seller_share_ratio BETWEEN 0 AND 1),
  min_charge_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (min_charge_inr >= 0),
  max_charge_inr NUMERIC(10, 2) CHECK (max_charge_inr IS NULL OR max_charge_inr >= min_charge_inr),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  effective_from TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  effective_until TIMESTAMPTZ,
  created_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT chk_logistics_ratio_sum CHECK (plaz_subsidy_ratio + seller_share_ratio <= 1)
);

CREATE TABLE public.logistics_shipments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  tracking_number TEXT NOT NULL UNIQUE,
  order_id UUID NOT NULL REFERENCES public.orders(id) ON DELETE RESTRICT,
  seller_id UUID NOT NULL REFERENCES public.sellers(id) ON DELETE RESTRICT,
  origin_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  destination_hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  rate_rule_id UUID REFERENCES public.logistics_rate_rules(id) ON DELETE SET NULL,
  scope public.delivery_scope NOT NULL,
  status public.shipment_status NOT NULL DEFAULT 'scheduled',
  actual_weight_kg NUMERIC(10, 3) NOT NULL CHECK (actual_weight_kg >= 0),
  volumetric_weight_kg NUMERIC(10, 3) NOT NULL DEFAULT 0 CHECK (volumetric_weight_kg >= 0),
  chargeable_weight_kg NUMERIC(10, 3) NOT NULL CHECK (chargeable_weight_kg >= 0),
  distance_km NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (distance_km >= 0),
  transport_mode TEXT, -- e.g. 'local_courier', 'reefer_truck', 'regional_carrier'
  external_carrier_name TEXT,
  external_awb TEXT,
  gross_logistics_cost_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (gross_logistics_cost_inr >= 0),
  plaz_subsidy_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (plaz_subsidy_inr >= 0),
  seller_share_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (seller_share_inr >= 0),
  customer_delivery_charge_inr NUMERIC(12, 2) NOT NULL DEFAULT 0 CHECK (customer_delivery_charge_inr >= 0),
  seller_dropped_at TIMESTAMPTZ,
  origin_received_at TIMESTAMPTZ,
  destination_received_at TIMESTAMPTZ,
  delivered_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_logistics_shipments_order ON public.logistics_shipments(order_id);
CREATE INDEX idx_logistics_shipments_status ON public.logistics_shipments(status);
CREATE INDEX idx_logistics_shipments_origin_hub ON public.logistics_shipments(origin_hub_id);
CREATE INDEX idx_logistics_shipments_dest_hub ON public.logistics_shipments(destination_hub_id);

CREATE TABLE public.delivery_assignments (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  shipment_id UUID NOT NULL REFERENCES public.logistics_shipments(id) ON DELETE CASCADE,
  delivery_partner_id UUID REFERENCES public.delivery_partners(id) ON DELETE SET NULL,
  assignment_type public.delivery_assignment_type NOT NULL,
  hub_id UUID REFERENCES public.collection_hubs(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'assigned'
    CHECK (status IN ('assigned', 'accepted', 'picked_up', 'in_transit', 'completed', 'failed', 'cancelled')),
  assigned_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
  partner_payout_inr NUMERIC(10, 2) NOT NULL DEFAULT 0 CHECK (partner_payout_inr >= 0),
  proof_of_delivery_path TEXT, -- private Storage path for POD photo/signature
  delivery_otp_verified BOOLEAN NOT NULL DEFAULT FALSE,
  pod_location GEOGRAPHY(POINT, 4326),
  pickup_confirmed_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX idx_delivery_assignments_partner ON public.delivery_assignments(delivery_partner_id);
CREATE INDEX idx_delivery_assignments_shipment ON public.delivery_assignments(shipment_id);

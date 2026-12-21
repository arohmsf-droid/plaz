export type UUID = string;

export interface GeoPoint {
  lat: number;
  lng: number;
}

export type InitialCategorySlug =
  | 'snacks'
  | 'dairy'
  | 'meat'
  | 'fruits-and-vegetables';

export type AccountStatus = 'pending' | 'active' | 'suspended' | 'rejected';

export type OrderStatus =
  | 'pending_payment'
  | 'confirmed'
  | 'seller_preparing'
  | 'sent_to_origin_hub'
  | 'hub_received'
  | 'quality_checked'
  | 'in_transit'
  | 'at_destination_hub'
  | 'out_for_delivery'
  | 'delivered'
  | 'cancelled'
  | 'refunded';

export type OrderType = 'standard' | 'pre_order' | 'batch_order' | 'subscription';

export type PaymentStatus =
  | 'initiated'
  | 'authorized'
  | 'captured'
  | 'failed'
  | 'refunded'
  | 'partially_refunded';

export interface ProductCategory {
  id: UUID;
  parentId: UUID | null;
  name: string;
  slug: string;
  description: string | null;
  isActive: boolean;
  sortOrder: number;
  requiresColdChain: boolean;
  requiresFssai: boolean;
}

export interface SellerSummary {
  id: UUID;
  userId: UUID;
  businessName: string;
  slug: string;
  status: AccountStatus;
  city: string;
  state: string;
  fssaiLicenseNumber: string | null;
  createdAt: string;
}

export interface CollectionHub {
  id: UUID;
  code: string;
  name: string;
  hubType: 'origin' | 'transit' | 'destination' | 'hybrid';
  city: string;
  state: string;
  postalCode: string;
  hasColdStorage: boolean;
  capacityKg: number;
  isActive: boolean;
  location: GeoPoint;
}

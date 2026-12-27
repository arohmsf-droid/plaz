export type ShipmentStatus =
  | 'scheduled'
  | 'awaiting_seller_dropoff'
  | 'received_at_origin_hub'
  | 'inspected'
  | 'consolidated'
  | 'in_transit'
  | 'received_at_destination_hub'
  | 'out_for_delivery'
  | 'delivered'
  | 'exception'
  | 'returned';

export type DeliveryAssignmentType = 'pickup' | 'hub_transfer' | 'last_mile';

export type DeliveryAssignmentStatus =
  | 'assigned'
  | 'accepted'
  | 'picked_up'
  | 'in_transit'
  | 'completed'
  | 'failed'
  | 'cancelled';

export type DeliveryExceptionCategory =
  | 'customer_unavailable'
  | 'invalid_address'
  | 'access_issue'
  | 'damaged_shipment'
  | 'quantity_mismatch'
  | 'missing_item'
  | 'rejected_delivery'
  | 'cold_chain_issue'
  | 'delay'
  | 'unsafe_drop_location'
  | 'other';

export type PartnerAccountStatus = 'pending' | 'active' | 'more_info' | 'rejected' | 'suspended';

export type DeliveryTab = 'home' | 'pickups' | 'hubs' | 'pod' | 'history' | 'profile';

export interface PartnerProfile {
  id: string;
  partner_code: string;
  vehicle_type: string;
  has_cold_box: boolean;
  status: PartnerAccountStatus;
  is_available: boolean;
  home_hub_id?: string | null;
  review_note?: string | null;
}

export interface AssignmentRow {
  id: string;
  shipment_id: string;
  assignment_type: DeliveryAssignmentType;
  hub_id: string | null;
  status: DeliveryAssignmentStatus;
  partner_payout_inr: number;
  delivery_otp_verified: boolean;
  notes: string | null;
  created_at: string;
  completed_at: string | null;
}

export interface ShipmentRow {
  id: string;
  tracking_number: string;
  order_id: string;
  seller_id: string;
  origin_hub_id: string | null;
  destination_hub_id: string | null;
  scope: string;
  status: ShipmentStatus;
  actual_weight_kg: number;
  origin_received_at: string | null;
  destination_received_at: string | null;
  delivered_at: string | null;
  created_at: string;
}

export interface HubOption {
  id: string;
  code: string;
  name: string;
  city: string;
  state: string;
}

export interface DeliveryAuthorisationRow {
  id: string;
  order_id: string;
  status: 'authorised' | 'revoked';
  drop_location: string;
  drop_instructions: string | null;
  consent_version: string;
  consented_at: string;
}

export interface NotificationRow {
  id: string;
  channel: string;
  title: string;
  body: string;
  read_at: string | null;
  created_at: string;
}

export interface GpsCoordinates {
  latitude: number;
  longitude: number;
  accuracyMeters?: number;
  capturedAt?: string;
}

export type EvidenceScanStatus = 'pending' | 'clean' | 'quarantined' | 'scan_failed';

export interface EvidenceUploadResult {
  ok: boolean;
  evidenceId?: string;
  storagePath?: string;
  scanStatus?: EvidenceScanStatus;
  sha256Checksum?: string | null;
  message: string;
}

export type OfflineActionStatus = 'queued' | 'needs_reconciliation' | 'expired' | 'quarantined';

export interface OfflineActionItem {
  id: string;
  schemaVersion: number;
  kind: 'assignment_status' | 'shipment_status';
  targetId: string;
  expectedFromStatus: string;
  nextStatus: string;
  hubId?: string;
  note?: string;
  idempotencyKey: string;
  userId?: string;
  partnerId?: string;
  queuedAt: string;
  expiresAt: string;
  attempts: number;
  lastAttemptAt?: string;
  lastError?: string;
  status: OfflineActionStatus;
}

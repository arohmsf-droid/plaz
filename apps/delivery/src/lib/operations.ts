import type {
  DeliveryAssignmentStatus,
  DeliveryExceptionCategory,
  GpsCoordinates,
  OfflineActionItem,
  PartnerAccountStatus,
  ShipmentStatus,
} from '../types';

export const DELIVERY_EXCEPTION_CATEGORIES: Array<{
  key: DeliveryExceptionCategory;
  label: string;
}> = [
  { key: 'customer_unavailable', label: 'Customer unavailable' },
  { key: 'invalid_address', label: 'Invalid address' },
  { key: 'access_issue', label: 'Access issue' },
  { key: 'damaged_shipment', label: 'Damaged shipment' },
  { key: 'quantity_mismatch', label: 'Quantity mismatch' },
  { key: 'missing_item', label: 'Missing item' },
  { key: 'rejected_delivery', label: 'Rejected delivery' },
  { key: 'cold_chain_issue', label: 'Cold-chain issue' },
  { key: 'delay', label: 'Delay' },
  { key: 'unsafe_drop_location', label: 'Unsafe drop location' },
  { key: 'other', label: 'Other' },
];

/**
 * Matches server-side `advance_shipment_status()` in migration 00032.
 * Note: `delivered` is intentionally excluded from generic partner transitions
 * because last-mile completion MUST go through `submit_delivery_pod()`.
 */
export const SHIPMENT_NEXT_STATUSES: Record<ShipmentStatus, ShipmentStatus[]> = {
  scheduled: [],
  awaiting_seller_dropoff: ['received_at_origin_hub', 'exception', 'returned'],
  received_at_origin_hub: ['inspected', 'exception', 'returned'],
  inspected: ['consolidated', 'in_transit', 'out_for_delivery', 'exception', 'returned'],
  consolidated: ['in_transit', 'exception', 'returned'],
  in_transit: ['received_at_destination_hub', 'out_for_delivery', 'exception', 'returned'],
  received_at_destination_hub: ['out_for_delivery', 'exception', 'returned'],
  out_for_delivery: ['exception', 'returned'],
  delivered: [],
  exception: ['returned'],
  returned: [],
};

/**
 * Safe client-initiated assignment transitions.
 * Partners can NEVER set `completed` directly; only `submit_delivery_pod()`
 * (or server-side OTP workflow) may complete an assignment.
 */
export const ASSIGNMENT_NEXT_STATUSES: Record<
  DeliveryAssignmentStatus,
  Array<'accepted' | 'picked_up' | 'in_transit' | 'failed'>
> = {
  assigned: ['accepted', 'failed'],
  accepted: ['picked_up', 'failed'],
  picked_up: ['in_transit', 'failed'],
  in_transit: ['failed'],
  completed: [],
  failed: [],
  cancelled: [],
};

const TRACKING_NUMBER_REGEX = /^TRK-[A-Z0-9-]{4,32}$/;

export function normalizeTrackingNumber(raw: string): string {
  return raw.trim().toUpperCase().replace(/\s+/g, '');
}

export function isValidTrackingNumber(raw: string): boolean {
  return TRACKING_NUMBER_REGEX.test(normalizeTrackingNumber(raw));
}

export function getNextShipmentStatuses(current: ShipmentStatus): ShipmentStatus[] {
  return SHIPMENT_NEXT_STATUSES[current] ?? [];
}

export function getNextAssignmentStatuses(
  current: DeliveryAssignmentStatus,
): Array<'accepted' | 'picked_up' | 'in_transit' | 'failed'> {
  return ASSIGNMENT_NEXT_STATUSES[current] ?? [];
}

export function isPartnerActive(status: PartnerAccountStatus | string | null | undefined): boolean {
  return status === 'active';
}

export function getPartnerLockoutMessage(status: PartnerAccountStatus | string | null | undefined): string | null {
  switch (status) {
    case 'active':
      return null;
    case 'pending':
      return 'Your partner account is pending KYC review. Operational actions and availability are locked until approved.';
    case 'more_info':
      return 'Additional KYC information is required before you can accept deliveries. Contact support or update documents on the Partner portal.';
    case 'rejected':
      return 'Your partner application was rejected. Operational actions are disabled.';
    case 'suspended':
      return 'Your partner account is suspended. You cannot accept assignments or update shipments.';
    default:
      return 'Partner account status could not be verified. Operational actions are disabled.';
  }
}

export interface GpsValidationResult {
  valid: boolean;
  coords?: GpsCoordinates;
  warning?: string;
  error?: string;
}

/**
 * Validates explicitly captured or entered GPS coordinates.
 * Never fabricates fallback coordinates when permission is denied or input is blank.
 */
export function validateGpsCoordinates(
  latInput: string | number,
  lngInput: string | number,
  accuracyMeters?: number,
): GpsValidationResult {
  const latStr = typeof latInput === 'string' ? latInput.trim() : String(latInput);
  const lngStr = typeof lngInput === 'string' ? lngInput.trim() : String(lngInput);
  if (!latStr || !lngStr) {
    return { valid: false, error: 'GPS latitude and longitude are required.' };
  }
  const latitude = Number(latStr);
  const longitude = Number(lngStr);
  if (!Number.isFinite(latitude) || !Number.isFinite(longitude)) {
    return { valid: false, error: 'GPS coordinates must be valid numbers.' };
  }
  if (latitude < -90 || latitude > 90) {
    return { valid: false, error: 'Latitude must be between -90 and 90.' };
  }
  if (longitude < -180 || longitude > 180) {
    return { valid: false, error: 'Longitude must be between -180 and 180.' };
  }
  if (accuracyMeters !== undefined && (!Number.isFinite(accuracyMeters) || accuracyMeters < 0)) {
    return { valid: false, error: 'GPS accuracy must be a non-negative number.' };
  }
  const warning =
    accuracyMeters !== undefined && accuracyMeters > 100
      ? `Low GPS accuracy (${Math.round(accuracyMeters)}m). Move to an open area for stronger evidence.`
      : undefined;

  return {
    valid: true,
    coords: {
      latitude,
      longitude,
      accuracyMeters,
      capturedAt: new Date().toISOString(),
    },
    warning,
  };
}

export interface PodReadinessInput {
  partnerStatus: PartnerAccountStatus | string | null | undefined;
  shipmentStatus: ShipmentStatus | null | undefined;
  hasAuthorisation: boolean;
  evidenceId: string | null | undefined;
  scanStatus: string | null | undefined;
  gpsValidation: GpsValidationResult;
  isSubmitting: boolean;
}

export interface PodReadinessResult {
  ready: boolean;
  reason?: string;
}

export function canSubmitDropAndGoPod(input: PodReadinessInput): PodReadinessResult {
  if (input.isSubmitting) {
    return { ready: false, reason: 'POD submission is already in progress.' };
  }
  if (!isPartnerActive(input.partnerStatus)) {
    return { ready: false, reason: 'Only active, approved delivery partners may submit POD.' };
  }
  if (input.shipmentStatus !== 'out_for_delivery') {
    return {
      ready: false,
      reason: `Shipment must be out_for_delivery before POD (current: ${input.shipmentStatus ?? 'unknown'}).`,
    };
  }
  if (!input.hasAuthorisation) {
    return {
      ready: false,
      reason: 'Customer Drop-and-Go authorisation is missing or revoked for this order.',
    };
  }
  if (!input.evidenceId || !input.evidenceId.trim()) {
    return { ready: false, reason: 'Upload a delivery photograph first.' };
  }
  if (input.scanStatus !== 'clean') {
    return {
      ready: false,
      reason: `Evidence scan must be clean before submitting POD (current: ${input.scanStatus ?? 'pending'}).`,
    };
  }
  if (!input.gpsValidation.valid) {
    return { ready: false, reason: input.gpsValidation.error ?? 'Valid GPS evidence is required.' };
  }
  return { ready: true };
}

export function validateExceptionReport(input: {
  category: DeliveryExceptionCategory | null | undefined;
  note: string;
}): { valid: boolean; formattedNote?: string; error?: string } {
  const validCat = DELIVERY_EXCEPTION_CATEGORIES.some((c) => c.key === input.category);
  if (!validCat || !input.category) {
    return { valid: false, error: 'Select a delivery exception category.' };
  }
  const trimmed = input.note.trim();
  if (trimmed.length < 5) {
    return { valid: false, error: 'Exception notes (minimum 5 characters) are mandatory.' };
  }
  return { valid: true, formattedNote: `[${input.category}] ${trimmed}` };
}

/**
 * Guard against stale or duplicate offline retries.
 * An offline action may only be replayed if the server's current status
 * still matches the status observed when the action was queued.
 */
export function canSafelyRetryOfflineAction(
  item: OfflineActionItem,
  serverCurrentStatus: string | null | undefined,
): { allowed: boolean; reason?: string } {
  if (!serverCurrentStatus) {
    return { allowed: false, reason: 'Cannot verify current server status before retry.' };
  }
  if (serverCurrentStatus === item.nextStatus) {
    return { allowed: false, reason: 'Already applied on server — safe to discard queued item.' };
  }
  if (serverCurrentStatus !== item.expectedFromStatus) {
    return {
      allowed: false,
      reason: `State drifted on server (${item.expectedFromStatus} → ${serverCurrentStatus}). Refresh before retrying.`,
    };
  }
  return { allowed: true };
}

export function formatInr(amount: number | string | null | undefined): string {
  const n = Number(amount ?? 0);
  if (!Number.isFinite(n)) return '₹0.00';
  return `₹${n.toFixed(2)}`;
}

export function formatShortDate(iso: string | null | undefined): string {
  if (!iso) return '—';
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return '—';
  return d.toISOString().slice(0, 16).replace('T', ' ');
}

export function humanizeStatus(status: string): string {
  return status.replace(/_/g, ' ').replace(/\b\w/g, (ch) => ch.toUpperCase());
}

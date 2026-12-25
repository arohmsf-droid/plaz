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

export interface ParsedBarcodeResult {
  ok: boolean;
  trackingNumber?: string;
  error?: string;
}

/**
 * Extracts and validates a PLAZ tracking number from a QR code or barcode payload.
 * Accepts plain `TRK-...` strings or URLs/deep links whose final path segment is a tracking number.
 */
export function parseScannedBarcodePayload(raw: string): ParsedBarcodeResult {
  const trimmed = (raw ?? '').trim();
  if (!trimmed) {
    return { ok: false, error: 'Empty barcode or QR payload.' };
  }
  let candidate = trimmed;
  if (/^(https?:\/\/|plaz:\/\/)/i.test(trimmed)) {
    const withoutQuery = trimmed.split(/[?#]/)[0] ?? '';
    const parts = withoutQuery.split('/').filter(Boolean);
    candidate = parts[parts.length - 1] ?? '';
  }
  const normalized = normalizeTrackingNumber(candidate);
  if (!TRACKING_NUMBER_REGEX.test(normalized)) {
    return {
      ok: false,
      error: `Invalid PLAZ tracking number: "${normalized.slice(0, 32)}". Expected TRK-XXXX format.`,
    };
  }
  return { ok: true, trackingNumber: normalized };
}

/**
 * Deduplicates rapid repeated barcode scanner callbacks for the same payload.
 */
export function createScanDeduper(cooldownMs = 2500) {
  let lastCode = '';
  let lastAt = 0;
  return {
    shouldAccept(code: string, nowMs = Date.now()): boolean {
      const normalized = normalizeTrackingNumber(code);
      if (!normalized) return false;
      if (normalized === lastCode && nowMs - lastAt < cooldownMs) {
        return false;
      }
      lastCode = normalized;
      lastAt = nowMs;
      return true;
    },
    reset(): void {
      lastCode = '';
      lastAt = 0;
    },
  };
}

/**
 * Ensures a captured GPS coordinate timestamp is fresh for the current POD event.
 * Prevents silently reusing stale locations from an earlier stop.
 */
export function isFreshGpsTimestamp(
  isoTimestamp: string | null | undefined,
  maxAgeMs = 120_000,
  nowMs = Date.now(),
): boolean {
  if (!isoTimestamp) return false;
  const captured = new Date(isoTimestamp).getTime();
  if (Number.isNaN(captured)) return false;
  const age = nowMs - captured;
  return age >= -5000 && age <= maxAgeMs;
}

export function isAuthSessionExpiredError(message: string | null | undefined): boolean {
  if (!message) return false;
  return /jwt expired|invalid jwt|session.*expired|refresh token.*not found|auth session missing|401/i.test(
    message,
  );
}

export function isNetworkErrorMessage(message: string | null | undefined): boolean {
  if (!message) return false;
  return /network request failed|failed to fetch|offline|timed? ?out|econnreset|enotfound/i.test(
    message,
  );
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
  options?: {
    authUserId?: string | null;
    authPartnerId?: string | null;
    partnerStatus?: PartnerAccountStatus | string | null;
    nowMs?: number;
  },
): { allowed: boolean; reason?: string } {
  const nowMs = options?.nowMs ?? Date.now();
  if (item.status && item.status !== 'queued') {
    return { allowed: false, reason: `Action is ${item.status} — not eligible for automatic replay.` };
  }
  if (item.expiresAt) {
    const expMs = new Date(item.expiresAt).getTime();
    if (Number.isNaN(expMs) || nowMs > expMs) {
      return { allowed: false, reason: 'Queued action has expired — discard safely.' };
    }
  }
  if (typeof item.attempts === 'number' && item.attempts >= 5) {
    return { allowed: false, reason: 'Max retry attempts reached — requires manual reconciliation.' };
  }
  if (options?.partnerStatus && !isPartnerActive(options.partnerStatus)) {
    return { allowed: false, reason: 'Partner account is not active — retry blocked.' };
  }
  if (options?.authUserId && item.userId && item.userId !== options.authUserId) {
    return { allowed: false, reason: 'Queued action belongs to a different user — quarantined.' };
  }
  if (options?.authPartnerId && item.partnerId && item.partnerId !== options.authPartnerId) {
    return { allowed: false, reason: 'Queued action belongs to a different partner — quarantined.' };
  }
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

export interface AvailabilityToggleGate {
  allowed: boolean;
  label: string;
  reason?: string;
}

/**
 * Determines whether the partner Online/Offline switch is interactive.
 * Only active, approved partners while online and idle may toggle availability.
 */
export function canTogglePartnerAvailability(input: {
  partnerStatus: PartnerAccountStatus | string | null | undefined;
  isOnline: boolean;
  isUpdating: boolean;
  currentValue: boolean;
}): AvailabilityToggleGate {
  if (input.isUpdating) {
    return { allowed: false, label: 'Updating...', reason: 'Availability update in progress.' };
  }
  if (!isPartnerActive(input.partnerStatus)) {
    return {
      allowed: false,
      label: 'Locked',
      reason: getPartnerLockoutMessage(input.partnerStatus) ?? 'Account must be active to go online.',
    };
  }
  if (!input.isOnline) {
    return {
      allowed: false,
      label: input.currentValue ? 'Online' : 'Offline',
      reason: 'Reconnect to the internet to change your availability.',
    };
  }
  return {
    allowed: true,
    label: input.currentValue ? 'Online' : 'Offline',
  };
}

/**
 * Server-authoritative availability toggle coordinator (F12.6D).
 * - Never performs optimistic mutations before server confirmation.
 * - Blocks concurrent overlapping switch attempts.
 * - Always restores the exact last confirmed server state on failure.
 */
export function createAvailabilityToggleController() {
  let inFlight = false;

  return {
    isUpdating(): boolean {
      return inFlight;
    },

    async toggle(input: {
      partnerStatus: PartnerAccountStatus | string | null | undefined;
      isOnline: boolean;
      lastConfirmed: boolean;
      nextValue: boolean;
      updateRpc: (
        next: boolean,
      ) => Promise<{ data: { is_available: boolean } | null; error: string | null }>;
    }): Promise<{
      updated: boolean;
      isAvailable: boolean;
      error?: string;
      sessionExpired?: boolean;
    }> {
      const gate = canTogglePartnerAvailability({
        partnerStatus: input.partnerStatus,
        isOnline: input.isOnline,
        isUpdating: inFlight,
        currentValue: input.lastConfirmed,
      });
      if (!gate.allowed) {
        return {
          updated: false,
          isAvailable: input.lastConfirmed,
          error: gate.reason,
        };
      }

      inFlight = true;
      try {
        const res = await input.updateRpc(input.nextValue);
        if (res.error || !res.data) {
          return {
            updated: false,
            isAvailable: input.lastConfirmed,
            error: res.error ?? 'Unable to update availability.',
            sessionExpired: isAuthSessionExpiredError(res.error),
          };
        }
        return {
          updated: true,
          isAvailable: Boolean(res.data.is_available),
        };
      } catch (err) {
        const message = (err as Error).message || 'Unable to update availability.';
        return {
          updated: false,
          isAvailable: input.lastConfirmed,
          error: message,
          sessionExpired: isAuthSessionExpiredError(message),
        };
      } finally {
        inFlight = false;
      }
    },
  };
}

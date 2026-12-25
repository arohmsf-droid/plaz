import { describe, expect, it, vi } from 'vitest';

vi.mock('expo-secure-store', () => ({
  getItemAsync: vi.fn(async () => null),
  setItemAsync: vi.fn(async () => undefined),
  deleteItemAsync: vi.fn(async () => undefined),
}));
import {
  DELIVERY_EXCEPTION_CATEGORIES,
  canSafelyRetryOfflineAction,
  canSubmitDropAndGoPod,
  createScanDeduper,
  formatInr,
  getNextAssignmentStatuses,
  getNextShipmentStatuses,
  getPartnerLockoutMessage,
  isAuthSessionExpiredError,
  isFreshGpsTimestamp,
  isNetworkErrorMessage,
  isPartnerActive,
  isValidTrackingNumber,
  normalizeTrackingNumber,
  parseScannedBarcodePayload,
  validateExceptionReport,
  validateGpsCoordinates,
} from '../src/lib/operations';
import {
  buildOrderEvidencePath,
  validateDeliveryEvidenceMeta,
} from '../src/lib/media';

const VALID_ORDER_ID = '11111111-1111-4111-8111-111111111111';
const VALID_EVIDENCE_ID = '22222222-2222-4222-8222-222222222222';

describe('delivery mobile tracking & state guards', () => {
  it('normalizes and validates TRK tracking numbers', () => {
    expect(normalizeTrackingNumber('  trk-2026 1224-abcd ')).toBe('TRK-20261224-ABCD');
    expect(isValidTrackingNumber('TRK-20261224-ABCD')).toBe(true);
    expect(isValidTrackingNumber('invalid-ref')).toBe(false);
    expect(isValidTrackingNumber('TRK-12')).toBe(false);
  });

  it('never exposes delivered via generic shipment transitions', () => {
    expect(getNextShipmentStatuses('out_for_delivery')).not.toContain('delivered');
    expect(getNextShipmentStatuses('out_for_delivery')).toEqual(['exception', 'returned']);
    expect(getNextShipmentStatuses('awaiting_seller_dropoff')).toContain('received_at_origin_hub');
    expect(getNextShipmentStatuses('delivered')).toEqual([]);
    expect(getNextShipmentStatuses('returned')).toEqual([]);
  });

  it('never exposes completed via generic assignment transitions', () => {
    expect(getNextAssignmentStatuses('assigned')).toEqual(['accepted', 'failed']);
    expect(getNextAssignmentStatuses('accepted')).toEqual(['picked_up', 'failed']);
    expect(getNextAssignmentStatuses('picked_up')).toEqual(['in_transit', 'failed']);
    expect(getNextAssignmentStatuses('in_transit')).toEqual(['failed']);
    expect(getNextAssignmentStatuses('completed')).toEqual([]);
  });

  it('locks operational access for non-active partners', () => {
    expect(isPartnerActive('active')).toBe(true);
    expect(getPartnerLockoutMessage('active')).toBeNull();
    for (const status of ['pending', 'more_info', 'rejected', 'suspended'] as const) {
      expect(isPartnerActive(status)).toBe(false);
      expect(getPartnerLockoutMessage(status)).toBeTruthy();
    }
  });
});

describe('delivery mobile GPS & Drop-and-Go POD gates', () => {
  it('rejects blank, non-numeric, and out-of-range GPS coordinates', () => {
    expect(validateGpsCoordinates('', '').valid).toBe(false);
    expect(validateGpsCoordinates('abc', '77.6').valid).toBe(false);
    expect(validateGpsCoordinates(95, 77.6).valid).toBe(false);
    expect(validateGpsCoordinates(12.97, 190).valid).toBe(false);
    expect(validateGpsCoordinates(12.97, 77.6, -5).valid).toBe(false);
  });

  it('accepts valid GPS coordinates and warns on low accuracy', () => {
    const ok = validateGpsCoordinates('12.9716', '77.5946', 25);
    expect(ok.valid).toBe(true);
    expect(ok.coords?.latitude).toBeCloseTo(12.9716);
    expect(ok.warning).toBeUndefined();

    const lowAcc = validateGpsCoordinates(12.9716, 77.5946, 180);
    expect(lowAcc.valid).toBe(true);
    expect(lowAcc.warning).toMatch(/Low GPS accuracy/i);
  });

  it('enforces all Drop-and-Go POD preconditions', () => {
    const baseGps = validateGpsCoordinates(12.9716, 77.5946, 20);
    const validInput = {
      partnerStatus: 'active' as const,
      shipmentStatus: 'out_for_delivery' as const,
      hasAuthorisation: true,
      evidenceId: VALID_EVIDENCE_ID,
      scanStatus: 'clean',
      gpsValidation: baseGps,
      isSubmitting: false,
    };

    expect(canSubmitDropAndGoPod(validInput).ready).toBe(true);
    expect(canSubmitDropAndGoPod({ ...validInput, isSubmitting: true }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, partnerStatus: 'pending' }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, shipmentStatus: 'in_transit' }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, hasAuthorisation: false }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, evidenceId: '' }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, scanStatus: 'pending' }).ready).toBe(false);
    expect(canSubmitDropAndGoPod({ ...validInput, scanStatus: 'infected' }).ready).toBe(false);
    expect(
      canSubmitDropAndGoPod({
        ...validInput,
        gpsValidation: { valid: false, error: 'GPS required' },
      }).ready,
    ).toBe(false);
  });
});

describe('delivery mobile exceptions, offline retry & evidence meta', () => {
  it('supports all 11 delivery exception categories and enforces note length', () => {
    expect(DELIVERY_EXCEPTION_CATEGORIES.length).toBe(11);
    expect(validateExceptionReport({ category: null, note: 'Valid note' }).valid).toBe(false);
    expect(validateExceptionReport({ category: 'delay', note: 'abc' }).valid).toBe(false);
    const ok = validateExceptionReport({
      category: 'cold_chain_issue',
      note: 'Ice pack melted during morning delay.',
    });
    expect(ok.valid).toBe(true);
    expect(ok.formattedNote).toBe('[cold_chain_issue] Ice pack melted during morning delay.');
  });

  it('prevents blind/stale offline action retries', () => {
    const queued = {
      id: 'q1',
      kind: 'assignment_status' as const,
      targetId: 'a1',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      queuedAt: new Date().toISOString(),
    };
    expect(canSafelyRetryOfflineAction(queued, null).allowed).toBe(false);
    expect(canSafelyRetryOfflineAction(queued, 'accepted').allowed).toBe(false);
    expect(canSafelyRetryOfflineAction(queued, 'failed').allowed).toBe(false);
    expect(canSafelyRetryOfflineAction(queued, 'assigned').allowed).toBe(true);
  });

  it('validates evidence metadata and blocks video or oversized files', () => {
    expect(
      validateDeliveryEvidenceMeta({
        orderId: VALID_ORDER_ID,
        evidenceId: VALID_EVIDENCE_ID,
        mimeType: 'image/jpeg',
        sizeBytes: 120_000,
      }).ok,
    ).toBe(true);
    expect(
      validateDeliveryEvidenceMeta({
        orderId: VALID_ORDER_ID,
        evidenceId: VALID_EVIDENCE_ID,
        mimeType: 'video/mp4',
        sizeBytes: 1000,
      }).ok,
    ).toBe(false);
    expect(
      validateDeliveryEvidenceMeta({
        orderId: VALID_ORDER_ID,
        evidenceId: 'not-a-uuid-v4',
        mimeType: 'image/png',
        sizeBytes: 1000,
      }).ok,
    ).toBe(false);
    expect(
      validateDeliveryEvidenceMeta({
        orderId: VALID_ORDER_ID,
        evidenceId: VALID_EVIDENCE_ID,
        mimeType: 'image/png',
        sizeBytes: 9 * 1024 * 1024,
      }).ok,
    ).toBe(false);
    expect(buildOrderEvidencePath(VALID_ORDER_ID, 'delivery_pod', VALID_EVIDENCE_ID, 'jpg')).toBe(
      `${VALID_ORDER_ID}/delivery_pod/${VALID_EVIDENCE_ID}.jpg`,
    );
  });

  it('formats INR payouts safely', () => {
    expect(formatInr(125.5)).toBe('₹125.50');
    expect(formatInr(null)).toBe('₹0.00');
  });
});

describe('delivery mobile F12.6A native scan, GPS freshness & session helpers', () => {
  it('parses plain and deep-link QR/barcode payloads and rejects malformed codes', () => {
    expect(parseScannedBarcodePayload('TRK-20261224-ABCD')).toEqual({
      ok: true,
      trackingNumber: 'TRK-20261224-ABCD',
    });
    expect(parseScannedBarcodePayload('plaz://track/trk-20261224-wxyz')).toEqual({
      ok: true,
      trackingNumber: 'TRK-20261224-WXYZ',
    });
    expect(parseScannedBarcodePayload('https://plaz.in/s/TRK-99887766?foo=1')).toEqual({
      ok: true,
      trackingNumber: 'TRK-99887766',
    });
    expect(parseScannedBarcodePayload('').ok).toBe(false);
    expect(parseScannedBarcodePayload('BAD-123').ok).toBe(false);
  });

  it('deduplicates rapid duplicate barcode scans within cooldown', () => {
    const deduper = createScanDeduper(2500);
    expect(deduper.shouldAccept('TRK-AAAA1111', 1000)).toBe(true);
    expect(deduper.shouldAccept('trk-aaaa1111', 2000)).toBe(false);
    expect(deduper.shouldAccept('TRK-AAAA1111', 4000)).toBe(true);
    expect(deduper.shouldAccept('TRK-BBBB2222', 4100)).toBe(true);
    deduper.reset();
    expect(deduper.shouldAccept('TRK-BBBB2222', 4200)).toBe(true);
  });

  it('enforces fresh GPS timestamps for Drop-and-Go POD', () => {
    const now = Date.parse('2026-12-24T05:30:00.000Z');
    expect(isFreshGpsTimestamp('2026-12-24T05:29:00.000Z', 120_000, now)).toBe(true);
    expect(isFreshGpsTimestamp('2026-12-24T05:25:00.000Z', 120_000, now)).toBe(false);
    expect(isFreshGpsTimestamp(null, 120_000, now)).toBe(false);
    expect(isFreshGpsTimestamp('not-a-date', 120_000, now)).toBe(false);
  });

  it('classifies auth-session expiry and network failures cleanly', () => {
    expect(isAuthSessionExpiredError('JWT expired')).toBe(true);
    expect(isAuthSessionExpiredError('Auth session missing!')).toBe(true);
    expect(isAuthSessionExpiredError('Row level security violation')).toBe(false);
    expect(isNetworkErrorMessage('Network request failed')).toBe(true);
    expect(isNetworkErrorMessage('TypeError: Failed to fetch')).toBe(true);
    expect(isNetworkErrorMessage('Invalid tracking number')).toBe(false);
  });
});

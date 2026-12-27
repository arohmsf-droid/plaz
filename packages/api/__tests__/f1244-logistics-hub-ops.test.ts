import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it } from 'vitest';
import {
  buildShipmentLabelData,
  buildShipmentQrPayload,
  encodeCode39Bars,
  getHubAssignmentStatus,
  parseShipmentQrPayload,
} from '../src/logistics-ops';

describe('F12.44 Logistics, Shipment QR Labels & Hub Assignment', () => {
  it('builds canonical zero-PII shipment QR payloads and rejects invalid tracking numbers', () => {
    const ok = buildShipmentQrPayload(' trk-20261226-ab12cd34 ');
    expect(ok.error).toBeNull();
    expect(ok.data).toBe('plaz://track/TRK-20261226-AB12CD34');

    const bad = buildShipmentQrPayload('CUSTOMER-PHONE-9876543210');
    expect(bad.data).toBeNull();
    expect(bad.error).toMatch(/Invalid tracking number format/i);

    const empty = buildShipmentQrPayload('');
    expect(empty.data).toBeNull();
  });

  it('parses plain and URI-wrapped QR/barcode scan payloads and rejects invalid codes', () => {
    expect(parseShipmentQrPayload('TRK-20261226-AB12CD34')).toEqual({
      ok: true,
      trackingNumber: 'TRK-20261226-AB12CD34',
    });
    expect(parseShipmentQrPayload('plaz://track/TRK-20261226-AB12CD34?src=label')).toEqual({
      ok: true,
      trackingNumber: 'TRK-20261226-AB12CD34',
    });
    expect(parseShipmentQrPayload('https://plaz.app/track/trk-20261226-ab12cd34')).toEqual({
      ok: true,
      trackingNumber: 'TRK-20261226-AB12CD34',
    });
    expect(parseShipmentQrPayload('').ok).toBe(false);
    expect(parseShipmentQrPayload('INVALID-CODE').ok).toBe(false);
    expect(parseShipmentQrPayload('plaz://track/NOT_VALID').ok).toBe(false);
  });

  it('builds printable shipment label metadata containing zero customer PII', () => {
    const res = buildShipmentLabelData({
      tracking_number: 'TRK-20261226-DEADBEEF',
      scope: 'same_state',
      actual_weight_kg: 1.5,
      status: 'awaiting_seller_dropoff',
      origin_hub_id: '11111111-1111-4111-8111-111111111111',
      destination_hub_id: '22222222-2222-4222-8222-222222222222',
    });
    expect(res.error).toBeNull();
    expect(res.data).toEqual({
      trackingNumber: 'TRK-20261226-DEADBEEF',
      qrPayload: 'plaz://track/TRK-20261226-DEADBEEF',
      scope: 'same_state',
      weightKg: '1.500',
      status: 'awaiting_seller_dropoff',
      originHubId: '11111111-1111-4111-8111-111111111111',
      destinationHubId: '22222222-2222-4222-8222-222222222222',
      hubAssignmentStatus: 'assigned',
    });
    const keys = Object.keys(res.data ?? {});
    for (const forbidden of ['customer', 'email', 'phone', 'address', 'otp', 'name']) {
      expect(keys.some((k) => k.toLowerCase().includes(forbidden))).toBe(false);
    }
  });

  it('computes hub assignment status accurately', () => {
    expect(getHubAssignmentStatus('a', 'b')).toBe('assigned');
    expect(getHubAssignmentStatus('a', null)).toBe('origin_only');
    expect(getHubAssignmentStatus(null, 'b')).toBe('destination_only');
    expect(getHubAssignmentStatus(null, null)).toBe('unassigned');
  });

  it('encodes deterministic Code 39 SVG barcode bars for tracking numbers', () => {
    const first = encodeCode39Bars('TRK-20261226-AB12CD34');
    const second = encodeCode39Bars('trk-20261226-ab12cd34');
    expect(first.error).toBeNull();
    expect(first.data?.bars.length).toBeGreaterThan(20);
    expect(first.data?.totalWidth).toBeGreaterThan(100);
    expect(first.data).toEqual(second.data);

    const invalid = encodeCode39Bars('TRK_INVALID!');
    expect(invalid.data).toBeNull();
    expect(invalid.error).toMatch(/Unsupported Code 39/i);
  });

  it('verifies migration 00053 and rollback SQL preserve security and avoid hardcoded hub IDs', () => {
    const repoRoot = path.resolve(__dirname, '../../..');
    const forwardPath = path.join(repoRoot, 'supabase/migrations/00053_shipment_hub_assignment.sql');
    const rollbackPath = path.join(repoRoot, 'supabase/migrations/rollback/00053_rollback.sql');
    const forwardSql = fs.readFileSync(forwardPath, 'utf8');
    const rollbackSql = fs.readFileSync(rollbackPath, 'utf8');

    expect(forwardSql).toContain('CREATE OR REPLACE FUNCTION public.seller_mark_shipment_ready');
    expect(forwardSql).toContain('SECURITY DEFINER');
    expect(forwardSql).toContain('SET search_path = public, pg_temp');
    expect(forwardSql).toContain('hub_serviceable_postal_codes');
    expect(forwardSql).toContain("'ambiguous'");
    expect(forwardSql).toContain("'unmapped'");
    expect(forwardSql).toContain('REVOKE ALL ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) FROM PUBLIC, anon;');
    expect(forwardSql).toContain('GRANT EXECUTE ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) TO authenticated;');
    // Zero hardcoded UUID literals in migration 00053
    expect(forwardSql).not.toMatch(/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/i);

    expect(rollbackSql).toContain('CREATE OR REPLACE FUNCTION public.seller_mark_shipment_ready');
    expect(rollbackSql).toContain('SECURITY DEFINER');
    expect(rollbackSql).toContain('SET search_path = public, pg_temp');
    expect(rollbackSql).toContain('REVOKE ALL ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) FROM PUBLIC, anon;');
    expect(rollbackSql).toContain('GRANT EXECUTE ON FUNCTION public.seller_mark_shipment_ready(UUID, NUMERIC, TEXT) TO authenticated;');
    expect(rollbackSql).not.toContain('hub_serviceable_postal_codes');
  });
});

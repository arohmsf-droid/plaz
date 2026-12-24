import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  getMissingPartnerDocs,
  maskDrivingLicence,
  registerDeliveryPartner,
  reviewPartnerDocument,
} from '../src/partner-kyc';

describe('F12.4A partner registration & KYC helpers', () => {
  it('masks driving licence numbers', () => {
    expect(maskDrivingLicence('KA0120200012345')).toBe('••••••••2345');
    expect(maskDrivingLicence('1234')).toBe('••••');
    expect(maskDrivingLicence(null)).toBeNull();
  });

  it('computes missing mandatory docs per partner type', () => {
    const missingInd = getMissingPartnerDocs('individual', [
      { document_type: 'identity_proof', status: 'approved', scan_status: 'clean' },
      { document_type: 'driving_licence', status: 'approved', scan_status: 'pending' },
    ]);
    expect(missingInd).toEqual(['driving_licence', 'vehicle_rc', 'address_proof']);

    const missingBiz = getMissingPartnerDocs('fleet_operator', [
      { document_type: 'business_registration', status: 'approved', scan_status: 'clean' },
      { document_type: 'pan_proof', status: 'approved', scan_status: 'clean' },
      { document_type: 'authorised_rep_id', status: 'approved', scan_status: 'clean' },
      { document_type: 'vehicle_rc', status: 'approved', scan_status: 'clean' },
    ]);
    expect(missingBiz).toEqual([]);
  });

  it('masks DL before RPC and enforces mandatory note on doc reject', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, partner_id: 'dp-1', partner_code: 'DP-1', status: 'pending' },
      error: null,
    });
    const client = { rpc } as unknown as SupabaseClient;

    await registerDeliveryPartner(client, {
      partnerType: 'individual',
      vehicleType: 'bike',
      drivingLicence: 'KA0120200012345',
    });
    expect(rpc).toHaveBeenCalledWith(
      'register_delivery_partner',
      expect.objectContaining({ p_driving_licence_masked: '••••••••2345' }),
    );

    const badReject = await reviewPartnerDocument(client, {
      documentId: 'doc-1',
      action: 'reject',
      note: 'no',
    });
    expect(badReject.error).toMatch(/min 5 characters/);
  });
});

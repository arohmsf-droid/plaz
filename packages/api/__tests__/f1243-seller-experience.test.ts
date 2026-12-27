import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  updateSellerOwnProfile,
  validateSellerEditableProfileInput,
} from '../src/seller-products';

const VALID_INPUT = {
  businessPhone: '+919876543210',
  businessEmail: 'seller@plaz.test',
  addressLine1: '12 Market Road, Gandhi Nagar',
  city: 'Chittoor',
  state: 'Andhra Pradesh',
  postalCode: '517001',
};

describe('F12.43 seller profile editing (safe non-KYC fields only)', () => {
  it('validates contact and address fields strictly', () => {
    expect(validateSellerEditableProfileInput(VALID_INPUT)).toBeNull();
    expect(validateSellerEditableProfileInput({ ...VALID_INPUT, businessEmail: 'bad' })).toMatch(
      /email/i,
    );
    expect(validateSellerEditableProfileInput({ ...VALID_INPUT, businessPhone: '123' })).toMatch(
      /phone/i,
    );
    expect(validateSellerEditableProfileInput({ ...VALID_INPUT, addressLine1: 'a' })).toMatch(
      /address/i,
    );
    expect(validateSellerEditableProfileInput({ ...VALID_INPUT, postalCode: '5170' })).toMatch(
      /PIN/i,
    );
  });

  it('updates only allowed contact/address columns scoped to owning seller_id', async () => {
    const eq = vi.fn().mockResolvedValue({ error: null });
    const update = vi.fn(() => ({ eq }));
    const client = {
      auth: { getUser: vi.fn().mockResolvedValue({ data: { user: { id: 'u-1' } }, error: null }) },
      from: vi.fn(() => ({
        select: () => ({
          eq: () => ({ maybeSingle: async () => ({ data: { id: 's-1' }, error: null }) }),
        }),
        update,
      })),
    } as unknown as SupabaseClient;

    const res = await updateSellerOwnProfile(client, VALID_INPUT);
    expect(res.error).toBeNull();
    expect(res.data).toEqual(VALID_INPUT);
    expect(update).toHaveBeenCalledWith({
      business_phone: VALID_INPUT.businessPhone,
      business_email: VALID_INPUT.businessEmail,
      address_line_1: VALID_INPUT.addressLine1,
      city: VALID_INPUT.city,
      state: VALID_INPUT.state,
      postal_code: VALID_INPUT.postalCode,
    });
    expect(eq).toHaveBeenCalledWith('id', 's-1');
    const payload = (update.mock.calls[0] as unknown[])[0] as Record<string, unknown>;
    expect(payload).not.toHaveProperty('status');
    expect(payload).not.toHaveProperty('gstin');
    expect(payload).not.toHaveProperty('fssai_license_number');
    expect(payload).not.toHaveProperty('payout_verified');
    expect(payload).not.toHaveProperty('slug');
  });
});

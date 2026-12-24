import { describe, expect, it } from 'vitest';
import { maskPan, sellerOnboardingSchema } from '../src/index';

describe('F12.2 seller onboarding validation & PAN masking', () => {
  it('masks PAN without exposing full value', () => {
    expect(maskPan('ABCDE1234F')).toBe('•••••1234•');
    expect(maskPan('invalid')).toBe('••••••');
    expect(maskPan(null)).toBeNull();
  });

  it('accepts valid onboarding payload with agreementAccepted=true', () => {
    const res = sellerOnboardingSchema.safeParse({
      businessName: 'Green Acres Farm',
      legalEntityType: 'fpo_cooperative',
      email: 'farm@example.com',
      phone: '+919876543210',
      addressLine1: '12 Farm Lane, Indiranagar',
      city: 'Bengaluru',
      state: 'Karnataka',
      postalCode: '560038',
      pickupPostalCode: '560038',
      pan: 'ABCDE1234F',
      payoutAccountLast4: '4321',
      payoutIfsc: 'HDFC0001234',
      agreementAccepted: true,
    });
    expect(res.success).toBe(true);
  });

  it('rejects onboarding when agreement is not accepted', () => {
    const res = sellerOnboardingSchema.safeParse({
      businessName: 'Green Acres Farm',
      email: 'farm@example.com',
      phone: '+919876543210',
      city: 'Bengaluru',
      state: 'Karnataka',
      postalCode: '560038',
      agreementAccepted: false,
    });
    expect(res.success).toBe(false);
  });

  it('rejects invalid PAN and invalid IFSC', () => {
    const badPan = sellerOnboardingSchema.safeParse({
      businessName: 'Green Acres Farm',
      email: 'farm@example.com',
      phone: '+919876543210',
      city: 'Bengaluru',
      state: 'Karnataka',
      postalCode: '560038',
      pan: '12345',
      agreementAccepted: true,
    });
    expect(badPan.success).toBe(false);

    const badIfsc = sellerOnboardingSchema.safeParse({
      businessName: 'Green Acres Farm',
      email: 'farm@example.com',
      phone: '+919876543210',
      city: 'Bengaluru',
      state: 'Karnataka',
      postalCode: '560038',
      payoutIfsc: 'BAD',
      agreementAccepted: true,
    });
    expect(badIfsc.success).toBe(false);
  });
});

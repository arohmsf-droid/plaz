import { describe, expect, it } from 'vitest';
import {
  calculateCheckoutSummary,
  classifyDeliveryScope,
  classifyExpiryBucket,
} from '../src';

describe('classifyDeliveryScope', () => {
  it('classifies same city, same state, and interstate accurately', () => {
    expect(classifyDeliveryScope('Hyderabad', 'Telangana', 'hyderabad ', 'Telangana')).toBe('same_city');
    expect(classifyDeliveryScope('Hyderabad', 'Telangana', 'Warangal', 'Telangana')).toBe('same_state');
    expect(classifyDeliveryScope('Hyderabad', 'Telangana', 'Bengaluru', 'Karnataka')).toBe('interstate');
  });
});

describe('calculateCheckoutSummary', () => {
  it('computes grand total with discount, platform fee, delivery, and tax', () => {
    const res = calculateCheckoutSummary({
      itemsSubtotalInr: 500,
      discountInr: 50,
      customerDeliveryChargeInr: 40,
      taxInr: 22.5,
      customerPlatformFeeRule: {
        id: 'pf-cust',
        name: 'Customer Convenience',
        target: 'customer',
        feeType: 'percentage',
        value: 2,
        minFeeInr: 5,
        maxFeeInr: 25,
        isActive: true,
      },
    });
    // taxable = 450, 2% = 9, grand = 450 + 9 + 40 + 22.5 = 521.5
    expect(res.customerPlatformFeeInr).toBe(9);
    expect(res.grandTotalInr).toBe(521.5);
  });
});

describe('classifyExpiryBucket', () => {
  const ref = new Date('2026-12-21T00:00:00Z');
  it('buckets expiry horizons accurately', () => {
    expect(classifyExpiryBucket('2026-12-10T00:00:00Z', ref)).toBe('expired');
    expect(classifyExpiryBucket('2026-12-25T00:00:00Z', ref)).toBe('critical_7d');
    expect(classifyExpiryBucket('2027-01-01T00:00:00Z', ref)).toBe('warning_14d');
    expect(classifyExpiryBucket('2027-01-15T00:00:00Z', ref)).toBe('upcoming_30d');
    expect(classifyExpiryBucket('2027-06-01T00:00:00Z', ref)).toBe('healthy');
  });
});

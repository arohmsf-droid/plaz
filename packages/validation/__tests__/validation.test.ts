import { describe, expect, it } from 'vitest';
import {
  custodyScanSchema,
  fssaiNumberSchema,
  loginSchema,
  logisticsRateRuleSchema,
  offerReservationSchema,
  otpCodeSchema,
} from '../src';

describe('validation schemas', () => {
  it('validates 14-digit FSSAI numbers', () => {
    expect(fssaiNumberSchema.safeParse('12345678901234').success).toBe(true);
    expect(fssaiNumberSchema.safeParse('12345').success).toBe(false);
  });

  it('validates login credentials', () => {
    expect(loginSchema.safeParse({ email: 'admin@plaz.local', password: 'password123' }).success).toBe(true);
    expect(loginSchema.safeParse({ email: 'bad', password: 'short' }).success).toBe(false);
  });

  it('rejects logistics rules where subsidy + seller share exceeds 100%', () => {
    const res = logisticsRateRuleSchema.safeParse({
      name: 'Invalid Rule',
      scope: 'same_city',
      baseFeeInr: 20,
      perKgRateInr: 10,
      perKmRateInr: 2,
      volumetricDivisor: 5000,
      hubHandlingFeeInr: 10,
      lastMileBaseFeeInr: 20,
      coldChainSurchargeInr: 15,
      plazSubsidyRatio: 0.7,
      sellerShareRatio: 0.4,
      minChargeInr: 30,
    });
    expect(res.success).toBe(false);
  });

  it('validates OTP codes, custody scans, and bounded reservation TTL', () => {
    expect(otpCodeSchema.safeParse('482910').success).toBe(true);
    expect(otpCodeSchema.safeParse('12').success).toBe(false);

    expect(
      custodyScanSchema.safeParse({ trackingNumber: 'PLZ-TRK-1001', stage: 'pickup' }).success,
    ).toBe(true);
    expect(
      custodyScanSchema.safeParse({ trackingNumber: 'x', stage: 'pickup' }).success,
    ).toBe(false);

    // TTL > 30 minutes rejected
    expect(
      offerReservationSchema.safeParse({
        offerId: '11111111-1111-4111-8111-111111111111',
        variantId: '22222222-2222-4222-8222-222222222222',
        unitsRequested: 2,
        idempotencyKey: 'checkout-key-1234',
        ttlMinutes: 999,
      }).success,
    ).toBe(false);

    // Short idempotency key rejected
    expect(
      offerReservationSchema.safeParse({
        offerId: '11111111-1111-4111-8111-111111111111',
        variantId: '22222222-2222-4222-8222-222222222222',
        unitsRequested: 2,
        idempotencyKey: 'abc',
        ttlMinutes: 15,
      }).success,
    ).toBe(false);

    expect(
      offerReservationSchema.safeParse({
        offerId: '11111111-1111-4111-8111-111111111111',
        variantId: '22222222-2222-4222-8222-222222222222',
        unitsRequested: 2,
        idempotencyKey: 'checkout-key-1234',
        ttlMinutes: 15,
      }).success,
    ).toBe(true);
  });
});

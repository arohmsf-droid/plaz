import { describe, expect, it } from 'vitest';
import { fssaiNumberSchema, loginSchema, logisticsRateRuleSchema } from '../src';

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
});

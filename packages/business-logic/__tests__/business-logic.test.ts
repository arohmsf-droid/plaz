import { describe, expect, it } from 'vitest';
import type { LogisticsRateRule, VerificationBadgeDefinition } from '@plaz/types';
import {
  calculateLogisticsCost,
  calculateSellerSettlement,
  calculateVolumetricWeightKg,
  evaluateBadgeEligibility,
} from '../src';

const sampleInterstateRule: LogisticsRateRule = {
  id: 'rule-interstate-1',
  name: 'Interstate Cold Chain Default',
  scope: 'interstate',
  categoryId: null,
  baseFeeInr: 40,
  perKgRateInr: 18,
  perKmRateInr: 0.25,
  volumetricDivisor: 5000,
  hubHandlingFeeInr: 25,
  lastMileBaseFeeInr: 35,
  coldChainSurchargeInr: 50,
  plazSubsidyRatio: 0.2,
  sellerShareRatio: 0.3,
  minChargeInr: 80,
  maxChargeInr: 1500,
  isActive: true,
  effectiveFrom: '2026-01-01T00:00:00Z',
  effectiveUntil: null,
};

describe('calculateVolumetricWeightKg', () => {
  it('computes volumetric weight from dimensions and divisor', () => {
    expect(calculateVolumetricWeightKg(50, 40, 25, 5000)).toBe(10);
  });

  it('rejects negative dimensions', () => {
    expect(() => calculateVolumetricWeightKg(-1, 10, 10, 5000)).toThrow();
  });
});

describe('calculateLogisticsCost', () => {
  it('uses the greater of actual and volumetric weight and splits charges cleanly', () => {
    const result = calculateLogisticsCost(sampleInterstateRule, {
      actualWeightKg: 4,
      lengthCm: 50,
      widthCm: 40,
      heightCm: 25, // volumetric = 10 kg > 4 kg actual
      distanceKm: 200,
      requiresColdChain: true,
    });

    // base 40 + weight 10*18(180) + distance 200*0.25(50) + hub 25 + cold 50 + lastMile 35 = 380
    expect(result.volumetricWeightKg).toBe(10);
    expect(result.chargeableWeightKg).toBe(10);
    expect(result.grossLogisticsCostInr).toBe(380);
    expect(result.plazSubsidyInr).toBe(76);
    expect(result.sellerShareInr).toBe(114);
    expect(result.customerDeliveryChargeInr).toBe(190);
  });

  it('rejects cost-share ratios exceeding 100%', () => {
    expect(() =>
      calculateLogisticsCost(
        { ...sampleInterstateRule, plazSubsidyRatio: 0.6, sellerShareRatio: 0.5 },
        { actualWeightKg: 2, lengthCm: 10, widthCm: 10, heightCm: 10, distanceKm: 10 },
      ),
    ).toThrow();
  });
});

describe('calculateSellerSettlement', () => {
  it('calculates net seller payout with commission, platform fee, subsidy, and delivery share', () => {
    const result = calculateSellerSettlement({
      orderItemSubtotalInr: 1000,
      promotionalDiscountInr: 100,
      platformSubsidyInr: 50,
      commissionRule: {
        id: 'comm-1',
        name: 'Snacks Standard',
        categoryId: null,
        sellerId: null,
        commissionType: 'percentage',
        value: 10,
        isActive: true,
      },
      sellerPlatformFeeRule: {
        id: 'fee-1',
        name: 'Seller Platform Fee',
        target: 'seller',
        feeType: 'fixed',
        value: 15,
        minFeeInr: 0,
        maxFeeInr: null,
        isActive: true,
      },
      sellerDeliveryShareInr: 35,
      refundedAmountInr: 0,
    });

    // Commissionable base = 1000 - 100 = 900 -> 10% = 90
    // Net = 1000 - 100 + 50 - 0 - 90 - 15 - 35 = 810
    expect(result.commissionInr).toBe(90);
    expect(result.sellerPlatformFeeInr).toBe(15);
    expect(result.netSellerPayoutInr).toBe(810);
  });
});

describe('evaluateBadgeEligibility', () => {
  const labBadge: VerificationBadgeDefinition = {
    id: 'badge-lab',
    code: 'PLAZ_LAB_VERIFIED',
    name: 'PLAZ Lab Verified',
    category: 'lab_testing',
    description: 'Backed by approved third-party lab report and facility inspection.',
    requiresLabReport: true,
    requiresFacilityInspection: true,
    requiresRegulatoryDocument: true,
    validityDays: 180,
    isActive: true,
  };

  it('blocks badge award when required evidence is missing', () => {
    const result = evaluateBadgeEligibility(labBadge, {
      hasApprovedRegulatoryDoc: true,
      hasApprovedLabReport: false,
      hasPassedInspection: true,
      hasVerifiedTraceability: false,
      evidenceExpiresAt: '2027-06-01T00:00:00Z',
    });

    expect(result.eligible).toBe(false);
    expect(result.missingRequirements.length).toBe(1);
    expect(result.missingRequirements[0]).toContain('lab report');
  });

  it('allows badge award only when all required evidence is valid and unexpired', () => {
    const result = evaluateBadgeEligibility(
      labBadge,
      {
        hasApprovedRegulatoryDoc: true,
        hasApprovedLabReport: true,
        hasPassedInspection: true,
        hasVerifiedTraceability: true,
        evidenceExpiresAt: '2027-06-01T00:00:00Z',
      },
      new Date('2026-12-21T00:00:00Z'),
    );

    expect(result.eligible).toBe(true);
    expect(result.missingRequirements).toEqual([]);
  });

  it('blocks badge award when supporting evidence has expired', () => {
    const result = evaluateBadgeEligibility(
      labBadge,
      {
        hasApprovedRegulatoryDoc: true,
        hasApprovedLabReport: true,
        hasPassedInspection: true,
        hasVerifiedTraceability: true,
        evidenceExpiresAt: '2026-01-01T00:00:00Z',
      },
      new Date('2026-12-21T00:00:00Z'),
    );

    expect(result.eligible).toBe(false);
    expect(result.missingRequirements.some((m) => m.includes('expired'))).toBe(true);
  });
});

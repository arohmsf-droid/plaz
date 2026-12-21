import type {
  PlatformFeeRule,
  SellerCommissionRule,
  SettlementCalculationInput,
  SettlementCalculationResult,
} from '@plaz/types';

function roundCurrency(value: number): number {
  return Math.round(value * 100) / 100;
}

export function calculatePlatformFee(baseAmountInr: number, rule: PlatformFeeRule): number {
  if (baseAmountInr < 0) {
    throw new Error('Base amount for platform fee must be non-negative.');
  }
  if (!rule.isActive) {
    return 0;
  }
  const raw =
    rule.feeType === 'fixed' ? rule.value : (baseAmountInr * rule.value) / 100;
  const clampedMin = Math.max(raw, rule.minFeeInr);
  const clampedMax = rule.maxFeeInr !== null ? Math.min(clampedMin, rule.maxFeeInr) : clampedMin;
  return roundCurrency(clampedMax);
}

export function calculateSellerCommission(
  baseAmountInr: number,
  rule: SellerCommissionRule,
): number {
  if (baseAmountInr < 0) {
    throw new Error('Base amount for commission must be non-negative.');
  }
  if (!rule.isActive) {
    return 0;
  }
  const raw =
    rule.commissionType === 'fixed' ? rule.value : (baseAmountInr * rule.value) / 100;
  return roundCurrency(Math.max(0, raw));
}

/**
 * Computes net seller payout using configurable rules.
 * Platform subsidies remain visible for ledger reconciliation and are not deducted from seller earnings.
 */
export function calculateSellerSettlement(
  input: SettlementCalculationInput,
): SettlementCalculationResult {
  const commissionableBase = Math.max(
    0,
    input.orderItemSubtotalInr - input.promotionalDiscountInr - input.refundedAmountInr,
  );

  const commissionInr = calculateSellerCommission(commissionableBase, input.commissionRule);
  const sellerPlatformFeeInr = input.sellerPlatformFeeRule
    ? calculatePlatformFee(commissionableBase, input.sellerPlatformFeeRule)
    : 0;

  const netSellerPayoutInr = roundCurrency(
    input.orderItemSubtotalInr -
      input.promotionalDiscountInr +
      input.platformSubsidyInr -
      input.refundedAmountInr -
      commissionInr -
      sellerPlatformFeeInr -
      input.sellerDeliveryShareInr,
  );

  return {
    grossOrderValueInr: roundCurrency(input.orderItemSubtotalInr),
    promotionalDiscountInr: roundCurrency(input.promotionalDiscountInr),
    platformSubsidyInr: roundCurrency(input.platformSubsidyInr),
    commissionInr,
    sellerPlatformFeeInr,
    sellerDeliveryShareInr: roundCurrency(input.sellerDeliveryShareInr),
    refundedAmountInr: roundCurrency(input.refundedAmountInr),
    netSellerPayoutInr,
  };
}

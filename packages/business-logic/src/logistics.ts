import type {
  LogisticsCostBreakdown,
  LogisticsRateRule,
  ShipmentDimensionsInput,
} from '@plaz/types';

function roundCurrency(value: number): number {
  return Math.round(value * 100) / 100;
}

/**
 * Calculates volumetric weight in kg using the rule's configurable divisor (commonly 5000 cm3/kg).
 */
export function calculateVolumetricWeightKg(
  lengthCm: number,
  widthCm: number,
  heightCm: number,
  volumetricDivisor: number,
): number {
  if (lengthCm < 0 || widthCm < 0 || heightCm < 0) {
    throw new Error('Shipment dimensions must be non-negative.');
  }
  if (volumetricDivisor <= 0) {
    throw new Error('Volumetric divisor must be greater than zero.');
  }
  return roundCurrency((lengthCm * widthCm * heightCm) / volumetricDivisor);
}

/**
 * Calculates configurable PLAZ hub-and-spoke logistics costs and splits them across
 * PLAZ subsidy, seller share, and customer delivery charge.
 * Zero prices are hardcoded — all rates come from LogisticsRateRule.
 */
export function calculateLogisticsCost(
  rule: LogisticsRateRule,
  input: ShipmentDimensionsInput,
): LogisticsCostBreakdown {
  if (input.actualWeightKg < 0 || input.distanceKm < 0) {
    throw new Error('Weight and distance must be non-negative.');
  }
  if (rule.plazSubsidyRatio < 0 || rule.sellerShareRatio < 0) {
    throw new Error('Cost-share ratios must be non-negative.');
  }
  if (rule.plazSubsidyRatio + rule.sellerShareRatio > 1) {
    throw new Error('Combined PLAZ subsidy and seller share ratios cannot exceed 1.');
  }

  const volumetricWeightKg = calculateVolumetricWeightKg(
    input.lengthCm,
    input.widthCm,
    input.heightCm,
    rule.volumetricDivisor,
  );
  const chargeableWeightKg = Math.max(input.actualWeightKg, volumetricWeightKg);

  const weightChargeInr = roundCurrency(chargeableWeightKg * rule.perKgRateInr);
  const distanceChargeInr = roundCurrency(input.distanceKm * rule.perKmRateInr);
  const coldChainSurchargeInr = input.requiresColdChain
    ? roundCurrency(rule.coldChainSurchargeInr)
    : 0;

  const rawTotal =
    rule.baseFeeInr +
    weightChargeInr +
    distanceChargeInr +
    rule.hubHandlingFeeInr +
    coldChainSurchargeInr +
    rule.lastMileBaseFeeInr;

  const clampedMin = Math.max(rawTotal, rule.minChargeInr);
  const grossLogisticsCostInr = roundCurrency(
    rule.maxChargeInr !== null ? Math.min(clampedMin, rule.maxChargeInr) : clampedMin,
  );

  const plazSubsidyInr = roundCurrency(grossLogisticsCostInr * rule.plazSubsidyRatio);
  const sellerShareInr = roundCurrency(grossLogisticsCostInr * rule.sellerShareRatio);
  const customerDeliveryChargeInr = roundCurrency(
    Math.max(0, grossLogisticsCostInr - plazSubsidyInr - sellerShareInr),
  );

  return {
    scope: rule.scope,
    actualWeightKg: roundCurrency(input.actualWeightKg),
    volumetricWeightKg,
    chargeableWeightKg: roundCurrency(chargeableWeightKg),
    baseFeeInr: roundCurrency(rule.baseFeeInr),
    weightChargeInr,
    distanceChargeInr,
    hubHandlingFeeInr: roundCurrency(rule.hubHandlingFeeInr),
    coldChainSurchargeInr,
    lastMileFeeInr: roundCurrency(rule.lastMileBaseFeeInr),
    grossLogisticsCostInr,
    plazSubsidyInr,
    sellerShareInr,
    customerDeliveryChargeInr,
    appliedRuleId: rule.id,
  };
}

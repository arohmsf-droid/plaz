export type DeliveryScope = 'same_city' | 'same_state' | 'interstate';

export type ShipmentStatus =
  | 'scheduled'
  | 'awaiting_seller_dropoff'
  | 'received_at_origin_hub'
  | 'inspected'
  | 'consolidated'
  | 'in_transit'
  | 'received_at_destination_hub'
  | 'out_for_delivery'
  | 'delivered'
  | 'exception'
  | 'returned';

export type DeliveryAssignmentType = 'pickup' | 'hub_transfer' | 'last_mile';

export interface LogisticsRateRule {
  id: string;
  name: string;
  scope: DeliveryScope;
  categoryId: string | null;
  baseFeeInr: number;
  perKgRateInr: number;
  perKmRateInr: number;
  volumetricDivisor: number;
  hubHandlingFeeInr: number;
  lastMileBaseFeeInr: number;
  coldChainSurchargeInr: number;
  /** Fraction (0..1) of total logistics cost subsidized by PLAZ. */
  plazSubsidyRatio: number;
  /** Fraction (0..1) borne by the seller. */
  sellerShareRatio: number;
  minChargeInr: number;
  maxChargeInr: number | null;
  isActive: boolean;
  effectiveFrom: string;
  effectiveUntil: string | null;
}

export interface ShipmentDimensionsInput {
  actualWeightKg: number;
  lengthCm: number;
  widthCm: number;
  heightCm: number;
  distanceKm: number;
  requiresColdChain?: boolean;
}

export interface LogisticsCostBreakdown {
  scope: DeliveryScope;
  actualWeightKg: number;
  volumetricWeightKg: number;
  chargeableWeightKg: number;
  baseFeeInr: number;
  weightChargeInr: number;
  distanceChargeInr: number;
  hubHandlingFeeInr: number;
  coldChainSurchargeInr: number;
  lastMileFeeInr: number;
  grossLogisticsCostInr: number;
  plazSubsidyInr: number;
  sellerShareInr: number;
  customerDeliveryChargeInr: number;
  appliedRuleId: string;
}

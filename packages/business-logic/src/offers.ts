import type { OfferStatus } from '@plaz/types';

function round3(value: number): number {
  return Math.round(value * 1000) / 1000;
}

export interface OfferCapacityState {
  status: OfferStatus;
  baseUnit: string;
  totalCapacityBase: number;
  reservedCapacityBase: number;
  confirmedCapacityBase: number;
  customerOrderDeadlineIso: string;
}

export interface VariantReservationRequest {
  packSizeBase: number;
  unitsRequested: number;
  minOrderQty: number;
  maxOrderQty: number;
}

export interface CapacityCheckResult {
  allowed: boolean;
  requiredBase: number;
  remainingBase: number;
  reason?: string;
}

/**
 * Converts pack variant units into the offer's shared base unit (e.g. 250g=0.25kg * 3 = 0.75kg).
 */
export function convertPackUnitsToBase(packSizeBase: number, units: number): number {
  if (packSizeBase <= 0 || units <= 0) {
    throw new Error('Pack size and units must be greater than zero.');
  }
  return round3(packSizeBase * units);
}

export function calculateRemainingCapacityBase(offer: OfferCapacityState): number {
  return round3(
    Math.max(0, offer.totalCapacityBase - offer.reservedCapacityBase - offer.confirmedCapacityBase),
  );
}

/**
 * Authoritative pre-reservation check mirrored in PostgreSQL RPC reserve_offer_capacity().
 */
export function evaluateOfferReservation(
  offer: OfferCapacityState,
  req: VariantReservationRequest,
  now: Date = new Date(),
): CapacityCheckResult {
  const remainingBase = calculateRemainingCapacityBase(offer);
  const requiredBase = convertPackUnitsToBase(req.packSizeBase, req.unitsRequested);

  if (offer.status !== 'open') {
    return {
      allowed: false,
      requiredBase,
      remainingBase,
      reason: `Offer is not open for pre-orders (status: ${offer.status}).`,
    };
  }

  const deadlineMs = new Date(offer.customerOrderDeadlineIso).getTime();
  if (Number.isNaN(deadlineMs) || now.getTime() >= deadlineMs) {
    return {
      allowed: false,
      requiredBase,
      remainingBase,
      reason: 'Customer order deadline has passed for this offer.',
    };
  }

  if (req.unitsRequested < req.minOrderQty || req.unitsRequested > req.maxOrderQty) {
    return {
      allowed: false,
      requiredBase,
      remainingBase,
      reason: `Quantity must be between ${req.minOrderQty} and ${req.maxOrderQty}.`,
    };
  }

  if (requiredBase > remainingBase) {
    return {
      allowed: false,
      requiredBase,
      remainingBase,
      reason: `Insufficient remaining capacity (${remainingBase} ${offer.baseUnit} left, ${requiredBase} ${offer.baseUnit} needed).`,
    };
  }

  return { allowed: true, requiredBase, remainingBase };
}

export interface ConfirmedOrderLineForSheet {
  variantLabel: string;
  packSizeBase: number;
  units: number;
}

export interface ProductionSheetRollup {
  totalBaseQuantity: number;
  byVariant: Record<string, { units: number; totalBase: number }>;
}

/**
 * Builds seller production/preparation sheet rollup after cutoff (§6).
 */
export function buildProductionSheetRollup(
  lines: ConfirmedOrderLineForSheet[],
): ProductionSheetRollup {
  const byVariant: Record<string, { units: number; totalBase: number }> = {};
  let totalBaseQuantity = 0;

  for (const line of lines) {
    const lineBase = convertPackUnitsToBase(line.packSizeBase, line.units);
    totalBaseQuantity = round3(totalBaseQuantity + lineBase);
    const existing = byVariant[line.variantLabel] ?? { units: 0, totalBase: 0 };
    byVariant[line.variantLabel] = {
      units: existing.units + line.units,
      totalBase: round3(existing.totalBase + lineBase),
    };
  }

  return { totalBaseQuantity, byVariant };
}

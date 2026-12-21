import type { DeliveryScope, PlatformFeeRule } from '@plaz/types';
import { calculatePlatformFee } from './commercial';

function roundCurrency(value: number): number {
  return Math.round(value * 100) / 100;
}

/**
 * Classifies shipment scope between seller location and customer destination.
 */
export function classifyDeliveryScope(
  originCity: string,
  originState: string,
  destCity: string,
  destState: string,
): DeliveryScope {
  const norm = (s: string) => s.trim().toLowerCase();
  if (norm(originState) !== norm(destState)) {
    return 'interstate';
  }
  if (norm(originCity) !== norm(destCity)) {
    return 'same_state';
  }
  return 'same_city';
}

export interface CheckoutSummaryInput {
  itemsSubtotalInr: number;
  discountInr: number;
  customerDeliveryChargeInr: number;
  taxInr: number;
  customerPlatformFeeRule?: PlatformFeeRule | null;
}

export interface CheckoutSummaryResult {
  itemsSubtotalInr: number;
  discountInr: number;
  taxableSubtotalInr: number;
  customerPlatformFeeInr: number;
  customerDeliveryChargeInr: number;
  taxInr: number;
  grandTotalInr: number;
}

/**
 * Computes transparent checkout grand total (strictly regulated payment gateway — no wallet).
 */
export function calculateCheckoutSummary(input: CheckoutSummaryInput): CheckoutSummaryResult {
  const taxableSubtotalInr = roundCurrency(
    Math.max(0, input.itemsSubtotalInr - input.discountInr),
  );
  const customerPlatformFeeInr = input.customerPlatformFeeRule
    ? calculatePlatformFee(taxableSubtotalInr, input.customerPlatformFeeRule)
    : 0;
  const grandTotalInr = roundCurrency(
    taxableSubtotalInr +
      customerPlatformFeeInr +
      Math.max(0, input.customerDeliveryChargeInr) +
      Math.max(0, input.taxInr),
  );

  return {
    itemsSubtotalInr: roundCurrency(input.itemsSubtotalInr),
    discountInr: roundCurrency(input.discountInr),
    taxableSubtotalInr,
    customerPlatformFeeInr,
    customerDeliveryChargeInr: roundCurrency(Math.max(0, input.customerDeliveryChargeInr)),
    taxInr: roundCurrency(Math.max(0, input.taxInr)),
    grandTotalInr,
  };
}

/**
 * Computes days until a compliance document / lab report / badge expires.
 */
export function daysUntilExpiry(
  expiresAtIso: string,
  referenceDate: Date = new Date(),
): number {
  const expiryMs = new Date(expiresAtIso).getTime();
  const refMs = referenceDate.getTime();
  return Math.ceil((expiryMs - refMs) / (1000 * 60 * 60 * 24));
}

export type ExpiryBucket = 'expired' | 'critical_7d' | 'warning_14d' | 'upcoming_30d' | 'healthy';

export function classifyExpiryBucket(
  expiresAtIso: string | null,
  referenceDate: Date = new Date(),
): ExpiryBucket {
  if (!expiresAtIso) return 'healthy';
  const days = daysUntilExpiry(expiresAtIso, referenceDate);
  if (days < 0) return 'expired';
  if (days <= 7) return 'critical_7d';
  if (days <= 14) return 'warning_14d';
  if (days <= 30) return 'upcoming_30d';
  return 'healthy';
}

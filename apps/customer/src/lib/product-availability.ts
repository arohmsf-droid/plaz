export interface ProductAvailabilityInput {
  isActive: boolean;
  approvalStatus: string;
  lifecycleStatus?: string | null;
  sellerActive: boolean | null;
  availableQuantity?: number | null;
}

export interface ProductAvailabilityResult {
  canAddToCart: boolean;
  maxQuantity: number;
  badgeLabel: string | null;
  reason: string | null;
  isOutOfStock: boolean;
}

export function evaluateProductAvailability(
  input: ProductAvailabilityInput,
): ProductAvailabilityResult {
  if (
    !input.isActive ||
    input.approvalStatus !== 'approved' ||
    (input.lifecycleStatus != null && input.lifecycleStatus !== 'published')
  ) {
    return {
      canAddToCart: false,
      maxQuantity: 0,
      badgeLabel: 'Unavailable',
      reason: 'This product is not currently approved, published, and active.',
      isOutOfStock: false,
    };
  }

  if (input.sellerActive === false) {
    return {
      canAddToCart: false,
      maxQuantity: 0,
      badgeLabel: 'Seller Unavailable',
      reason: 'This seller is not currently active for customer orders.',
      isOutOfStock: false,
    };
  }

  if (input.availableQuantity !== undefined && input.availableQuantity !== null) {
    const qty = Math.floor(Number(input.availableQuantity));
    if (!Number.isFinite(qty) || qty <= 0) {
      return {
        canAddToCart: false,
        maxQuantity: 0,
        badgeLabel: 'Out of Stock',
        reason: 'Currently out of stock. Check back once the seller updates inventory.',
        isOutOfStock: true,
      };
    }
    return {
      canAddToCart: true,
      maxQuantity: qty,
      badgeLabel: qty <= 5 ? `Only ${qty} left` : 'In Stock',
      reason: null,
      isOutOfStock: false,
    };
  }

  // Note: public.inventory is RLS-restricted to seller/ops_admin; server-side
  // cart_add_item & checkout RPCs remain authoritative for live stock checks.
  return {
    canAddToCart: true,
    maxQuantity: 999,
    badgeLabel: null,
    reason: null,
    isOutOfStock: false,
  };
}

export function isStockUnavailableError(message: string): boolean {
  return /out of stock|insufficient|inventory|not available|no inventory|available_quantity/i.test(
    message,
  );
}

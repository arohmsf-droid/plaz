import { describe, expect, it } from 'vitest';
import {
  evaluateProductAvailability,
  isStockUnavailableError,
} from '../src/lib/product-availability';

describe('evaluateProductAvailability', () => {
  it('disables add-to-cart and marks Out of Stock when availableQuantity is 0', () => {
    const res = evaluateProductAvailability({
      isActive: true,
      approvalStatus: 'approved',
      lifecycleStatus: 'published',
      sellerActive: true,
      availableQuantity: 0,
    });
    expect(res.canAddToCart).toBe(false);
    expect(res.isOutOfStock).toBe(true);
    expect(res.badgeLabel).toBe('Out of Stock');
    expect(res.maxQuantity).toBe(0);
  });

  it('caps maxQuantity to positive available stock and flags low stock', () => {
    const low = evaluateProductAvailability({
      isActive: true,
      approvalStatus: 'approved',
      lifecycleStatus: 'published',
      sellerActive: true,
      availableQuantity: 3,
    });
    expect(low.canAddToCart).toBe(true);
    expect(low.maxQuantity).toBe(3);
    expect(low.badgeLabel).toBe('Only 3 left');

    const healthy = evaluateProductAvailability({
      isActive: true,
      approvalStatus: 'approved',
      lifecycleStatus: 'published',
      sellerActive: true,
      availableQuantity: 25,
    });
    expect(healthy.canAddToCart).toBe(true);
    expect(healthy.maxQuantity).toBe(25);
    expect(healthy.badgeLabel).toBe('In Stock');
  });

  it('blocks purchase when seller is inactive', () => {
    const res = evaluateProductAvailability({
      isActive: true,
      approvalStatus: 'approved',
      lifecycleStatus: 'published',
      sellerActive: false,
      availableQuantity: 10,
    });
    expect(res.canAddToCart).toBe(false);
    expect(res.badgeLabel).toBe('Seller Unavailable');
  });

  it('blocks purchase for unpublished, paused, or unapproved products', () => {
    expect(
      evaluateProductAvailability({
        isActive: false,
        approvalStatus: 'approved',
        lifecycleStatus: 'published',
        sellerActive: true,
      }).canAddToCart,
    ).toBe(false);

    expect(
      evaluateProductAvailability({
        isActive: true,
        approvalStatus: 'pending',
        lifecycleStatus: 'draft',
        sellerActive: true,
      }).canAddToCart,
    ).toBe(false);

    expect(
      evaluateProductAvailability({
        isActive: true,
        approvalStatus: 'approved',
        lifecycleStatus: 'paused',
        sellerActive: true,
      }).canAddToCart,
    ).toBe(false);
  });

  it('defers to server-side inventory RPC when stock is RLS-restricted (undefined/null)', () => {
    const res = evaluateProductAvailability({
      isActive: true,
      approvalStatus: 'approved',
      lifecycleStatus: 'published',
      sellerActive: true,
    });
    expect(res.canAddToCart).toBe(true);
    expect(res.isOutOfStock).toBe(false);
    expect(res.maxQuantity).toBe(999);
  });
});

describe('isStockUnavailableError', () => {
  it('detects stock/inventory errors from server RPCs', () => {
    expect(isStockUnavailableError('Insufficient inventory for product')).toBe(true);
    expect(isStockUnavailableError('Item is out of stock')).toBe(true);
    expect(isStockUnavailableError('No inventory row found')).toBe(true);
    expect(isStockUnavailableError('Network timeout')).toBe(false);
  });
});

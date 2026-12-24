import { describe, expect, it } from 'vitest';
import { formatServiceabilityError } from '../src/cart-orders';

describe('formatServiceabilityError', () => {
  it('maps server serviceability reasons to friendly customer messages', () => {
    expect(
      formatServiceabilityError('Delivery serviceability check failed: customer_delivery_not_serviceable'),
    ).toBe('Delivery not available to this PIN code.');
    expect(
      formatServiceabilityError('Delivery serviceability check failed: seller_pickup_not_serviceable'),
    ).toBe('Seller pickup is currently unavailable for one or more items in your cart.');
    expect(
      formatServiceabilityError('Delivery serviceability check failed: invalid_customer_postal_code'),
    ).toBe('Your selected delivery address PIN code needs correction (6 numeric digits required).');
    expect(
      formatServiceabilityError('Delivery serviceability check failed: invalid_seller_postal_code'),
    ).toBe('Seller pickup address PIN code is unavailable.');
    expect(formatServiceabilityError('Insufficient stock for product')).toBe(
      'Insufficient stock for product',
    );
  });
});

import { describe, expect, it } from 'vitest';
import { validateBatchInput } from '../src/inventory-batches';

describe('F12.3 batch & expiry validation', () => {
  it('accepts valid future batch', () => {
    expect(
      validateBatchInput({
        batchCode: 'LOT-2027-01',
        totalQuantity: 50,
        availableQuantity: 40,
        expiresAt: '2099-12-31',
      }),
    ).toBeNull();
  });

  it('rejects available > total and short batch code', () => {
    expect(
      validateBatchInput({ batchCode: 'A', totalQuantity: 10, availableQuantity: 5 }),
    ).toMatch(/at least 2/);
    expect(
      validateBatchInput({ batchCode: 'LOT-1', totalQuantity: 10, availableQuantity: 15 }),
    ).toMatch(/exceed total/);
  });

  it('blocks expired batch with positive available stock', () => {
    expect(
      validateBatchInput({
        batchCode: 'LOT-EXP',
        totalQuantity: 10,
        availableQuantity: 2,
        expiresAt: '2020-01-01',
      }),
    ).toMatch(/Expired batch/);
    expect(
      validateBatchInput({
        batchCode: 'LOT-EXP-0',
        totalQuantity: 10,
        availableQuantity: 0,
        expiresAt: '2020-01-01',
      }),
    ).toBeNull();
  });
});

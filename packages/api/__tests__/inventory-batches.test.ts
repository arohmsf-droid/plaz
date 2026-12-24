import { describe, expect, it } from 'vitest';
import { summarizeBatchAvailability, validateBatchInput } from '../src/inventory-batches';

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

  it('excludes expired, zero-qty, and closed preorder batches from availability summary', () => {
    const summary = summarizeBatchAvailability(
      [
        {
          id: '1',
          product_id: 'p1',
          batch_code: 'OLD',
          manufactured_at: null,
          harvested_at: null,
          expires_at: '2026-12-01',
          total_quantity: 10,
          available_quantity: 5,
          min_batch_order_qty: null,
          preorder_closes_at: null,
        },
        {
          id: '2',
          product_id: 'p1',
          batch_code: 'ZERO',
          manufactured_at: null,
          harvested_at: null,
          expires_at: '2027-01-10',
          total_quantity: 10,
          available_quantity: 0,
          min_batch_order_qty: null,
          preorder_closes_at: null,
        },
        {
          id: '3',
          product_id: 'p1',
          batch_code: 'CLOSED',
          manufactured_at: null,
          harvested_at: null,
          expires_at: '2027-01-10',
          total_quantity: 10,
          available_quantity: 4,
          min_batch_order_qty: null,
          preorder_closes_at: '2026-12-01T00:00:00Z',
        },
        {
          id: '4',
          product_id: 'p1',
          batch_code: 'FRESH-A',
          manufactured_at: null,
          harvested_at: '2026-12-20',
          expires_at: '2026-12-30',
          total_quantity: 20,
          available_quantity: 12,
          min_batch_order_qty: null,
          preorder_closes_at: '2026-12-28T00:00:00Z',
        },
        {
          id: '5',
          product_id: 'p1',
          batch_code: 'FRESH-B',
          manufactured_at: null,
          harvested_at: null,
          expires_at: '2027-01-05',
          total_quantity: 10,
          available_quantity: 8,
          min_batch_order_qty: null,
          preorder_closes_at: null,
        },
      ],
      '2026-12-24',
      '2026-12-24T04:00:00Z',
    );
    expect(summary.activeBatchCount).toBe(2);
    expect(summary.totalAvailable).toBe(20);
    expect(summary.nearestExpiry).toBe('2026-12-30');
    expect(summary.batches.map((b) => b.batch_code)).toEqual(['FRESH-A', 'FRESH-B']);
  });
});

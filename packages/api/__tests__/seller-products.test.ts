import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  createSellerProduct,
  fetchPublicProductById,
  slugifyProductName,
  validateSellerProductInput,
} from '../src/seller-products';

describe('seller-products API contracts (Phase 2 Batch B)', () => {
  it('validates required fields, price/MRP bounds, weight, tax, and shelf life', () => {
    expect(
      validateSellerProductInput({
        categoryId: 'cat-1',
        sku: 'FV-TOM-1',
        name: 'Tomatoes',
        unitLabel: 'kg',
        netWeightKg: 1,
        basePriceInr: 100,
        mrpInr: 120,
        taxRatePercent: 5,
        shelfLifeDays: 7,
      }),
    ).toBeNull();

    expect(
      validateSellerProductInput({
        categoryId: 'cat-1',
        sku: 'FV-TOM-1',
        name: 'Tomatoes',
        unitLabel: 'kg',
        netWeightKg: 0,
        basePriceInr: 100,
      }),
    ).toMatch(/Net weight/i);

    expect(
      validateSellerProductInput({
        categoryId: 'cat-1',
        sku: 'FV-TOM-1',
        name: 'Tomatoes',
        unitLabel: 'kg',
        netWeightKg: 1,
        basePriceInr: 100,
        mrpInr: 80,
      }),
    ).toMatch(/MRP/i);
  });

  it('never sends approval/organic/active privileged fields when creating a product', async () => {
    let insertedPayload: Record<string, unknown> = {};
    const supabase = {
      auth: { getUser: vi.fn().mockResolvedValue({ data: { user: { id: 'u-1' } }, error: null }) },
      from: (table: string) => {
        if (table === 'sellers') {
          return {
            select: () => ({
              eq: () => ({ maybeSingle: () => Promise.resolve({ data: { id: 's-1' }, error: null }) }),
            }),
          };
        }
        return {
          insert: (payload: Record<string, unknown>) => {
            insertedPayload = payload;
            return {
              select: () => ({
                single: () => Promise.resolve({ data: { id: 'p-1', ...payload }, error: null }),
              }),
            };
          },
        };
      },
    } as unknown as SupabaseClient;

    const res = await createSellerProduct(supabase, {
      categoryId: 'cat-1',
      sku: 'fv-tom-1',
      name: 'Heirloom Tomatoes',
      unitLabel: 'kg',
      netWeightKg: 1,
      basePriceInr: 120,
    });

    expect(res.error).toBeNull();
    expect(insertedPayload.seller_id).toBe('s-1');
    expect(insertedPayload.sku).toBe('FV-TOM-1');
    expect(insertedPayload.approval_status).toBeUndefined();
    expect(insertedPayload.lifecycle_status).toBeUndefined();
    expect(insertedPayload.is_active).toBeUndefined();
    expect(insertedPayload.has_verified_organic_evidence).toBeUndefined();
    expect(slugifyProductName('Heirloom Tomatoes!', 'FV-1')).toBe('heirloom-tomatoes-fv-1');
  });

  it('explicitly filters customer product reads to approved + active only', async () => {
    const eqCalls: Array<[string, unknown]> = [];
    const chain = {
      select: () => chain,
      eq: (col: string, val: unknown) => {
        eqCalls.push([col, val]);
        return chain;
      },
      maybeSingle: () => Promise.resolve({ data: null, error: null }),
    };
    const supabase = { from: () => chain } as unknown as SupabaseClient;

    await fetchPublicProductById(supabase, 'p-1');
    expect(eqCalls).toContainEqual(['approval_status', 'approved']);
    expect(eqCalls).toContainEqual(['is_active', true]);
  });
});

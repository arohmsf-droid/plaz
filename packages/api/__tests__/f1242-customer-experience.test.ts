import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  filterPublicProducts,
  searchPublicProducts,
  fetchPublicProductsBySellerId,
  type PublicProductRow,
} from '../src/seller-products';
import { createCustomerComplaint, fetchCustomerComplaints } from '../src/marketplace';

const SAMPLE_PRODUCTS: PublicProductRow[] = [
  {
    id: 'p-1',
    seller_id: 's-1',
    category_id: 'cat-dairy',
    name: 'Farm Fresh Milk',
    slug: 'farm-fresh-milk',
    short_description: 'Chilled A2 milk',
    description: null,
    unit_label: '1 L',
    net_weight_kg: 1,
    base_price_inr: 90,
    mrp_inr: 100,
    tax_rate_percent: 0,
    shelf_life_days: 3,
    requires_cold_chain: true,
    is_subscription_eligible: false,
    is_preorder_eligible: false,
    is_batch_order_eligible: false,
    origin_region: 'Chittoor',
    ingredients: null,
    allergens: null,
    storage_instructions: null,
    has_verified_organic_evidence: false,
    approval_status: 'approved',
    lifecycle_status: 'published',
    is_active: true,
  },
  {
    id: 'p-2',
    seller_id: 's-1',
    category_id: 'cat-snacks',
    name: 'Millet Murukku',
    slug: 'millet-murukku',
    short_description: 'Crispy roasted snack',
    description: null,
    unit_label: '250 g',
    net_weight_kg: 0.25,
    base_price_inr: 150,
    mrp_inr: 180,
    tax_rate_percent: 5,
    shelf_life_days: 30,
    requires_cold_chain: false,
    is_subscription_eligible: false,
    is_preorder_eligible: false,
    is_batch_order_eligible: false,
    origin_region: 'Bengaluru',
    ingredients: null,
    allergens: null,
    storage_instructions: null,
    has_verified_organic_evidence: false,
    approval_status: 'approved',
    lifecycle_status: 'published',
    is_active: true,
  },
  {
    id: 'p-pending',
    seller_id: 's-1',
    category_id: 'cat-dairy',
    name: 'Pending Ghee',
    slug: 'pending-ghee',
    short_description: 'Not yet approved',
    description: null,
    unit_label: '500 ml',
    net_weight_kg: 0.5,
    base_price_inr: 450,
    mrp_inr: null,
    tax_rate_percent: 0,
    shelf_life_days: 90,
    requires_cold_chain: false,
    is_subscription_eligible: false,
    is_preorder_eligible: false,
    is_batch_order_eligible: false,
    origin_region: 'Chittoor',
    ingredients: null,
    allergens: null,
    storage_instructions: null,
    has_verified_organic_evidence: false,
    approval_status: 'pending',
    lifecycle_status: 'draft',
    is_active: true,
  },
  {
    id: 'p-rejected',
    seller_id: 's-2',
    category_id: 'cat-dairy',
    name: 'Rejected Paneer',
    slug: 'rejected-paneer',
    short_description: null,
    description: null,
    unit_label: '200 g',
    net_weight_kg: 0.2,
    base_price_inr: 110,
    mrp_inr: null,
    tax_rate_percent: 0,
    shelf_life_days: 5,
    requires_cold_chain: true,
    is_subscription_eligible: false,
    is_preorder_eligible: false,
    is_batch_order_eligible: false,
    origin_region: null,
    ingredients: null,
    allergens: null,
    storage_instructions: null,
    has_verified_organic_evidence: false,
    approval_status: 'rejected',
    lifecycle_status: 'rejected',
    is_active: true,
  },
];

describe('F12.42 customer search, filters & storefront API', () => {
  it('excludes pending and rejected products and supports combined filters', () => {
    expect(filterPublicProducts(SAMPLE_PRODUCTS, {}).map((p) => p.id)).toEqual(['p-1', 'p-2']);
    expect(
      filterPublicProducts(SAMPLE_PRODUCTS, { query: 'milk', coldChainOnly: true }).map((p) => p.id),
    ).toEqual(['p-1']);
    expect(
      filterPublicProducts(SAMPLE_PRODUCTS, { minPrice: 100, maxPrice: 200 }).map((p) => p.id),
    ).toEqual(['p-2']);
    expect(
      filterPublicProducts(SAMPLE_PRODUCTS, { categoryId: 'cat-dairy', availableOnly: true }).map(
        (p) => p.id,
      ),
    ).toEqual(['p-1']);
  });

  it('applies approved/active guards and seller/category filters in searchPublicProducts', async () => {
    const eq = vi.fn().mockReturnThis();
    const gte = vi.fn().mockReturnThis();
    const lte = vi.fn().mockReturnThis();
    const or = vi.fn().mockReturnThis();
    const order = vi.fn().mockReturnThis();
    const limit = vi.fn().mockResolvedValue({ data: [SAMPLE_PRODUCTS[0]], error: null });

    const client = {
      from: vi.fn((table: string) => {
        if (table === 'product_categories') {
          return {
            select: () => ({
              eq: () => ({
                eq: () => ({
                  maybeSingle: async () => ({ data: { id: 'cat-dairy' }, error: null }),
                }),
              }),
            }),
          };
        }
        return { select: () => ({ eq, gte, lte, or, order, limit }) };
      }),
    } as unknown as SupabaseClient;

    const res = await searchPublicProducts(client, {
      query: 'milk,test',
      categorySlug: 'dairy',
      minPrice: 50,
      maxPrice: 120,
      coldChainOnly: true,
    });
    expect(res.error).toBeNull();
    expect(res.data?.map((p) => p.id)).toEqual(['p-1']);
    expect(eq).toHaveBeenCalledWith('approval_status', 'approved');
    expect(eq).toHaveBeenCalledWith('is_active', true);
    expect(eq).toHaveBeenCalledWith('category_id', 'cat-dairy');
    expect(or).toHaveBeenCalledWith('name.ilike.%milk test%,short_description.ilike.%milk test%');

    const bySeller = await fetchPublicProductsBySellerId(client, 's-1');
    expect(bySeller.error).toBeNull();
    expect(eq).toHaveBeenCalledWith('seller_id', 's-1');
  });
});

describe('F12.42 customer support complaints persistence', () => {
  it('rejects invalid input and unauthenticated submissions without inserting', async () => {
    const insert = vi.fn();
    const client = {
      auth: { getUser: vi.fn().mockResolvedValue({ data: { user: null }, error: null }) },
      from: vi.fn(() => ({ insert })),
    } as unknown as SupabaseClient;

    const badSubj = await createCustomerComplaint(client, {
      category: 'quality',
      subject: 'hi',
      description: 'This description is long enough.',
    });
    expect(badSubj.data).toBeNull();
    expect(badSubj.error).toMatch(/Subject/i);

    const unauth = await createCustomerComplaint(client, {
      category: 'quality',
      subject: 'Milk sour',
      description: 'The milk bottle arrived sour today.',
    });
    expect(unauth.data).toBeNull();
    expect(unauth.error).toMatch(/sign in/i);
    expect(insert).not.toHaveBeenCalled();

    const emptyTickets = await fetchCustomerComplaints(client);
    expect(emptyTickets).toEqual({ data: [], error: null });
  });

  it('persists complaint strictly under authenticated customer_id and returns ticket_number', async () => {
    const insert = vi.fn((row: Record<string, unknown>) => ({
      select: () => ({
        single: async () => ({
          data: { id: 'cmp-1', status: 'open', resolution_notes: null, created_at: '2026-12-26', ...row },
          error: null,
        }),
      }),
    }));
    const client = {
      auth: { getUser: vi.fn().mockResolvedValue({ data: { user: { id: 'u-1' } }, error: null }) },
      from: vi.fn((table: string) => {
        if (table === 'customers') {
          return {
            select: () => ({
              eq: () => ({ maybeSingle: async () => ({ data: { id: 'c-1' }, error: null }) }),
            }),
          };
        }
        return { insert };
      }),
    } as unknown as SupabaseClient;

    const res = await createCustomerComplaint(client, {
      category: 'delivery',
      subject: 'Delayed delivery',
      description: 'Order was delayed by 2 hours beyond window.',
    });
    expect(res.error).toBeNull();
    expect(res.data?.customer_id).toBe('c-1');
    expect(res.data?.ticket_number).toMatch(/^TKT-/);
    expect(insert).toHaveBeenCalledTimes(1);
  });
});

import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  adminLegalRestrictEvidence,
  adminProcessRefund,
  adminResolveHeldSettlement,
  fetchCustomerOrdersBundle,
  fetchPublicCollectionHubs,
  fetchPublicSellerBySlug,
  fetchSellerOrderSummary,
  getDeliveryQuote,
  hasAnyRole,
  markNotificationRead,
} from '../src/marketplace';

function makeQueryMock(response: { data: unknown; error: { message: string } | null }) {
  const chain: Record<string, unknown> = {};
  const methods = ['select', 'eq', 'order', 'limit', 'update', 'insert'];
  for (const m of methods) {
    chain[m] = vi.fn().mockReturnValue(chain);
  }
  chain.maybeSingle = vi.fn().mockResolvedValue(response);
  chain.single = vi.fn().mockResolvedValue(response);
  chain.then = (onFulfilled: (v: unknown) => unknown) => Promise.resolve(response).then(onFulfilled);
  return chain;
}

describe('packages/api marketplace contracts (Milestone A2)', () => {
  it('queries safe public views instead of restricted raw tables', async () => {
    const tables: string[] = [];
    const supabase = {
      from: (table: string) => {
        tables.push(table);
        return makeQueryMock({ data: null, error: null });
      },
    } as unknown as SupabaseClient;

    await fetchPublicSellerBySlug(supabase, 'fresh-farm');
    await fetchPublicCollectionHubs(supabase);
    await fetchSellerOrderSummary(supabase);
    await fetchCustomerOrdersBundle(supabase);

    expect(tables).toContain('public_seller_profiles');
    expect(tables).not.toContain('sellers');
    expect(tables).toContain('public_collection_hubs');
    expect(tables).not.toContain('collection_hubs');
    expect(tables).toContain('seller_order_summary');
    expect(tables).toContain('customer_shipment_summary');
    expect(tables).toContain('customer_payments_view');
  });

  it('updates ONLY read_at in markNotificationRead (00014 guard compliant)', async () => {
    const updateSpy = vi.fn();
    const chain = {
      update: (payload: unknown) => {
        updateSpy(payload);
        return { eq: vi.fn().mockResolvedValue({ error: null }) };
      },
    };
    const supabase = { from: () => chain } as unknown as SupabaseClient;

    const res = await markNotificationRead(supabase, 'n-1');
    expect(res.error).toBeNull();
    expect(updateSpy).toHaveBeenCalledTimes(1);
    const arg = updateSpy.mock.calls[0][0] as Record<string, unknown>;
    expect(Object.keys(arg)).toEqual(['read_at']);
  });

  it('wires RPCs and A1 Edge Functions with exact parameter names and checks roles', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true }, error: null });
    const invoke = vi.fn().mockResolvedValue({ data: { status: 'processing' }, error: null });
    const supabase = { rpc, functions: { invoke } } as unknown as SupabaseClient;

    await getDeliveryQuote(supabase, { scope: 'same_city', actualWeightKg: 2 });
    expect(rpc).toHaveBeenCalledWith('calculate_delivery_quote', expect.objectContaining({
      p_scope: 'same_city',
      p_actual_weight_kg: 2,
    }));

    await adminResolveHeldSettlement(supabase, {
      settlementId: 's-1',
      decision: 'seller_remitted_offline',
      reason: 'Finance verified manual recovery',
      resolutionNotes: 'Bank UTR verified manually by finance team.',
    });
    expect(rpc).toHaveBeenCalledWith('resolve_held_settlement', expect.objectContaining({
      p_settlement_id: 's-1',
      p_decision: 'seller_remitted_offline',
      p_resolution_notes: 'Bank UTR verified manually by finance team.',
      p_actor_user_id: null,
    }));

    const shortNotesRes = await adminResolveHeldSettlement(supabase, {
      settlementId: 's-1',
      decision: 'disputed',
      reason: 'Valid reason',
      resolutionNotes: 'short',
    });
    expect(shortNotesRes.error).toMatch(/at least 10 characters/i);

    await adminLegalRestrictEvidence(supabase, {
      table: 'product_images',
      id: 'img-1',
      reason: 'Court preservation notice received',
    });
    expect(rpc).toHaveBeenCalledWith('legal_restrict_evidence', expect.objectContaining({
      p_table: 'product_images',
      p_id: 'img-1',
    }));

    await adminProcessRefund(supabase, { refundId: 'r-1' });
    expect(invoke).toHaveBeenCalledWith('refunds-process', { body: { refundId: 'r-1' } });

    expect(hasAnyRole(['customer'], ['admin', 'seller'])).toBe(false);
    expect(hasAnyRole(['delivery_partner'], ['delivery_partner', 'admin'])).toBe(true);
  });
});

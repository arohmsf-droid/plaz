import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  buildOrderRevisionIfReady,
  respondToOrderRevision,
} from '../src/order-revisions';

describe('order-revisions API contracts (Phase 3 Batch D2)', () => {
  it('invokes build_order_revision_if_ready RPC', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true, revision_required: true, status: 'awaiting_customer' }, error: null });
    const supabase = { rpc } as unknown as SupabaseClient;
    const res = await buildOrderRevisionIfReady(supabase, 'ord-1');
    expect(res.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('build_order_revision_if_ready', { p_order_id: 'ord-1' });
  });

  it('invokes customer_respond_order_revision RPC for accept/cancel', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, revision_id: 'rev-1', status: 'accepted', payable_amount_inr: 345 },
      error: null,
    });
    const supabase = { rpc } as unknown as SupabaseClient;
    const res = await respondToOrderRevision(supabase, 'rev-1', 'accept', 'Confirmed');
    expect(res.error).toBeNull();
    expect(res.data?.status).toBe('accepted');
    expect(rpc).toHaveBeenCalledWith('customer_respond_order_revision', {
      p_revision_id: 'rev-1',
      p_decision: 'accept',
      p_note: 'Confirmed',
    });
  });
});

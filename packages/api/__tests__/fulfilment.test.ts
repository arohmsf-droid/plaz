import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  adminResolveFulfilmentException,
  respondToFulfilmentGroup,
} from '../src/fulfilment';

describe('fulfilment API contracts (Phase 3 Batch D)', () => {
  it('enforces >= 5-char reason for reject/partially_accepted and invokes RPC', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: {
        ok: true,
        fulfilment_group_id: 'fg-1',
        order_id: 'ord-1',
        acceptance_status: 'partially_accepted',
        accepted_units: 1,
        rejected_units: 1,
        inventory_released_units: 1,
      },
      error: null,
    });
    const supabase = { rpc } as unknown as SupabaseClient;

    expect((await respondToFulfilmentGroup(supabase, 'fg-1', 'rejected', 'no')).error).toMatch(/min 5 characters/i);
    expect((await respondToFulfilmentGroup(supabase, 'fg-1', 'partially_accepted', '')).error).toMatch(/min 5 characters/i);
    expect(rpc).not.toHaveBeenCalled();

    const ok = await respondToFulfilmentGroup(supabase, 'fg-1', 'partially_accepted', 'Short harvest', [
      { order_item_id: 'oi-1', accepted_quantity: 1 },
    ]);
    expect(ok.error).toBeNull();
    expect(ok.data?.inventory_released_units).toBe(1);
    expect(rpc).toHaveBeenCalledWith('seller_respond_fulfilment_group', {
      p_group_id: 'fg-1',
      p_decision: 'partially_accepted',
      p_reason: 'Short harvest',
      p_item_decisions: [{ order_item_id: 'oi-1', accepted_quantity: 1 }],
    });
  });

  it('requires >= 5-char reason for admin exception resolution', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, fulfilment_group_id: 'fg-1', acceptance_status: 'recovery_in_progress' },
      error: null,
    });
    const supabase = { rpc } as unknown as SupabaseClient;

    expect((await adminResolveFulfilmentException(supabase, 'fg-1', 'recovery_in_progress', 'bad')).error).toMatch(/min 5 characters/i);
    expect(rpc).not.toHaveBeenCalled();

    const res = await adminResolveFulfilmentException(supabase, 'fg-1', 'recovery_in_progress', 'Finding backup farm');
    expect(res.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('admin_resolve_fulfilment_exception', {
      p_group_id: 'fg-1',
      p_decision: 'recovery_in_progress',
      p_reason: 'Finding backup farm',
    });
  });
});

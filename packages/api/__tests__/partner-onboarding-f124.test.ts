import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import { partnerSetAvailability, reviewDeliveryPartner } from '../src/logistics-ops';

describe('F12.4 partner availability & review API helpers', () => {
  it('enforces mandatory note (min 5 chars) for reject/more_info/suspend before calling RPC', async () => {
    const rpc = vi.fn();
    const client = { rpc } as unknown as SupabaseClient;

    for (const action of ['reject', 'more_info', 'suspend'] as const) {
      const res = await reviewDeliveryPartner(client, { partnerId: 'dp-1', action, note: 'no' });
      expect(res.data).toBeNull();
      expect(res.error).toMatch(/min 5 characters/);
    }
    expect(rpc).not.toHaveBeenCalled();
  });

  it('calls partner_set_availability and review_delivery_partner RPCs cleanly', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, partner_id: 'dp-1', status: 'active', is_available: true },
      error: null,
    });
    const client = { rpc } as unknown as SupabaseClient;

    const avail = await partnerSetAvailability(client, true);
    expect(avail.data?.is_available).toBe(true);
    expect(rpc).toHaveBeenCalledWith('partner_set_availability', { p_is_available: true });

    const rev = await reviewDeliveryPartner(client, {
      partnerId: 'dp-1',
      action: 'approve',
      note: 'Verified DL and vehicle',
      homeHubId: 'hub-1',
    });
    expect(rev.data?.ok).toBe(true);
    expect(rpc).toHaveBeenCalledWith('review_delivery_partner', {
      p_partner_id: 'dp-1',
      p_action: 'approve',
      p_note: 'Verified DL and vehicle',
      p_home_hub_id: 'hub-1',
    });
  });
});

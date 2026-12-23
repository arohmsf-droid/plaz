import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  adminAssignDeliveryPartner,
  advanceShipmentStatus,
  sellerMarkShipmentReady,
} from '../src/logistics-ops';

describe('logistics-ops API contracts (Phase 3 Batch E)', () => {
  it('invokes seller_mark_shipment_ready and admin_assign_delivery_partner RPCs', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true }, error: null });
    const supabase = { rpc } as unknown as SupabaseClient;

    await sellerMarkShipmentReady(supabase, 'ord-1', 2.5, 'Packed cold');
    expect(rpc).toHaveBeenCalledWith('seller_mark_shipment_ready', {
      p_order_id: 'ord-1',
      p_actual_weight_kg: 2.5,
      p_note: 'Packed cold',
    });

    await adminAssignDeliveryPartner(supabase, 'ship-1', 'dp-1', 'pickup', 'hub-1', 'Morning pickup');
    expect(rpc).toHaveBeenCalledWith('admin_assign_delivery_partner', {
      p_shipment_id: 'ship-1',
      p_partner_id: 'dp-1',
      p_assignment_type: 'pickup',
      p_hub_id: 'hub-1',
      p_notes: 'Morning pickup',
    });
  });

  it('enforces mandatory reason for exception/returned and quantity discrepancies', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true }, error: null });
    const supabase = { rpc } as unknown as SupabaseClient;

    expect((await advanceShipmentStatus(supabase, { shipmentId: 's-1', nextStatus: 'exception', note: 'no' })).error)
      .toMatch(/min 5 characters/i);
    expect((await advanceShipmentStatus(supabase, { shipmentId: 's-1', nextStatus: 'received_at_origin_hub', quantityExpected: 5, quantityObserved: 4, note: '' })).error)
      .toMatch(/Discrepancy note/i);
    expect(rpc).not.toHaveBeenCalled();

    await advanceShipmentStatus(supabase, {
      shipmentId: 's-1',
      nextStatus: 'received_at_origin_hub',
      quantityExpected: 5,
      quantityObserved: 4,
      note: 'One box crushed in transit',
    });
    expect(rpc).toHaveBeenCalledWith('advance_shipment_status', {
      p_shipment_id: 's-1',
      p_next_status: 'received_at_origin_hub',
      p_quantity_expected: 5,
      p_quantity_observed: 4,
      p_note: 'One box crushed in transit',
      p_hub_id: null,
    });
  });
});

import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  addToCustomerCart,
  createOrderFromCart,
  generateCheckoutIdempotencyKey,
  previewCartCheckout,
  removeCartItem,
  updateCartItemQuantity,
  upsertSellerInventory,
} from '../src/cart-orders';

describe('cart-orders API contracts (Phase 3 Batch C)', () => {
  it('validates quantity bounds and routes cart mutations through locked RPCs', async () => {
    const rpc = vi.fn().mockImplementation((fn: string) => {
      if (fn === 'cart_remove_item') return Promise.resolve({ data: { ok: true, removed: true }, error: null });
      return Promise.resolve({ data: { ok: true, cart_item_id: 'ci-1', quantity: 2 }, error: null });
    });
    const supabase = { rpc } as unknown as SupabaseClient;
    expect((await addToCustomerCart(supabase, 'p-1', 0)).error).toMatch(/1 and 999/i);
    expect((await addToCustomerCart(supabase, 'p-1', -2)).error).toMatch(/1 and 999/i);
    expect((await addToCustomerCart(supabase, 'p-1', 1.5)).error).toMatch(/1 and 999/i);
    expect(rpc).not.toHaveBeenCalled();

    const added = await addToCustomerCart(supabase, 'p-1', 2);
    expect(added.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('cart_add_item', { p_product_id: 'p-1', p_quantity: 2 });

    const updated = await updateCartItemQuantity(supabase, 'ci-1', 2);
    expect(updated.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('cart_update_item_qty', { p_cart_item_id: 'ci-1', p_quantity: 2 });

    const removed = await removeCartItem(supabase, 'ci-1');
    expect(removed.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('cart_remove_item', { p_cart_item_id: 'ci-1' });
  });

  it('invokes create_order_from_cart RPC without sending prices, totals, or customer_id', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: {
        ok: true,
        idempotent: false,
        order_id: 'ord-1',
        order_number: 'PLZ-20261223-ABCD1234',
        status: 'pending_payment',
        currency: 'INR',
        items_subtotal_inr: 200,
        discount_inr: 0,
        customer_platform_fee_inr: 10,
        customer_delivery_charge_inr: 40,
        tax_inr: 10,
        grand_total_inr: 260,
      },
      error: null,
    });
    const supabase = { rpc } as unknown as SupabaseClient;
    const key = generateCheckoutIdempotencyKey();
    expect(key.length).toBeGreaterThanOrEqual(8);

    const bad = await createOrderFromCart(supabase, {
      deliveryAddressId: '',
      idempotencyKey: key,
    });
    expect(bad.error).toMatch(/address/i);
    expect(rpc).not.toHaveBeenCalled();

    const ok = await createOrderFromCart(supabase, {
      deliveryAddressId: 'addr-1',
      idempotencyKey: key,
      allowEquivalentReplacement: true,
      notes: 'Leave at gate',
    });
    expect(ok.error).toBeNull();
    expect(ok.data?.status).toBe('pending_payment');
    expect(rpc).toHaveBeenCalledWith('create_order_from_cart', {
      p_delivery_address_id: 'addr-1',
      p_idempotency_key: key,
      p_order_type: 'standard',
      p_allow_equivalent_replacement: true,
      p_notes: 'Leave at gate',
    });
  });

  it('calls preview_cart_checkout RPC for server-calculated totals', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { grand_total_inr: 260 }, error: null });
    const supabase = { rpc } as unknown as SupabaseClient;
    const res = await previewCartCheckout(supabase, 'addr-1');
    expect(res.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('preview_cart_checkout', {
      p_delivery_address_id: 'addr-1',
      p_order_type: 'standard',
    });
  });

  it('rejects negative inventory quantities and never sets reserved_quantity', async () => {
    const upsert = vi.fn().mockReturnValue({
      select: () => ({
        single: () =>
          Promise.resolve({
            data: { id: 'inv-1', product_id: 'p-1', seller_id: 's-1', available_quantity: 10, reserved_quantity: 0, low_stock_threshold: 5 },
            error: null,
          }),
      }),
    });
    const supabase = {
      auth: { getUser: vi.fn().mockResolvedValue({ data: { user: { id: 'u-1' } }, error: null }) },
      from: (table: string) =>
        table === 'sellers'
          ? { select: () => ({ eq: () => ({ maybeSingle: () => Promise.resolve({ data: { id: 's-1' }, error: null }) }) }) }
          : { upsert },
    } as unknown as SupabaseClient;

    expect((await upsertSellerInventory(supabase, 'p-1', -1)).error).toMatch(/non-negative/i);
    const res = await upsertSellerInventory(supabase, 'p-1', 10, 5);
    expect(res.error).toBeNull();
    expect(upsert.mock.calls[0]?.[0]).not.toHaveProperty('reserved_quantity');
  });
});

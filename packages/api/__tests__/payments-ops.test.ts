import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  adminFetchOrderPaymentHistory,
  adminResolveReconciliationException,
  adminSearchPayments,
  expireStalePaymentAttempts,
} from '../src/payments';

describe('Batch F3 payment ops API wrappers', () => {
  it('rejects reconciliation resolution with notes shorter than 10 chars', async () => {
    const rpc = vi.fn();
    const res = await adminResolveReconciliationException(
      { rpc } as unknown as SupabaseClient,
      'exc-1',
      'resolved',
      'too short',
    );
    expect(res.error).toMatch(/min 10 characters/);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('calls expire_stale_payment_attempts with null orderId for batch cleanup', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, expired_count: 2, expired_payment_ids: ['p1', 'p2'], executed_at: '2026-12-23T00:00:00Z' },
      error: null,
    });
    const res = await expireStalePaymentAttempts({ rpc } as unknown as SupabaseClient);
    expect(res.error).toBeNull();
    expect(res.data?.expired_count).toBe(2);
    expect(rpc).toHaveBeenCalledWith('expire_stale_payment_attempts', { p_order_id: null });
  });

  it('applies date-range filters on adminSearchPayments and fetches order history safely', async () => {
    const gteSpy = vi.fn().mockReturnThis();
    const lteSpy = vi.fn().mockReturnThis();
    const query = {
      select: vi.fn().mockReturnThis(),
      order: vi.fn().mockReturnThis(),
      limit: vi.fn().mockReturnThis(),
      eq: vi.fn().mockReturnThis(),
      gte: gteSpy,
      lte: lteSpy,
      then: (resolve: (v: unknown) => void) => resolve({ data: [], error: null }),
    };
    const supabase = { from: vi.fn(() => query) } as unknown as SupabaseClient;
    await adminSearchPayments(supabase, { fromDate: '2026-12-01', toDate: '2026-12-31' });
    expect(gteSpy).toHaveBeenCalledWith('created_at', '2026-12-01T00:00:00.000Z');
    expect(lteSpy).toHaveBeenCalledWith('created_at', '2026-12-31T23:59:59.999Z');

    const hist = await adminFetchOrderPaymentHistory(supabase, 'ord-123');
    expect(hist.error).toBeNull();
  });
});

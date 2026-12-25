import { describe, expect, it, vi } from 'vitest';
import { computeHmacSha256Hex } from '../_shared/payment-gateway';
import { RazorpayAdapter } from '../_shared/razorpay-adapter';
import { handlePaymentsWebhook } from '../payments-webhook/handler';
import { handleVerifyPaymentCallback } from '../payments-verify-callback/handler';
import { handleRefundsProcess } from '../refunds-process/handler';

describe('Batch F2 — webhook crash recovery & callback verification', () => {
  it('retries a stuck failed webhook event on 23505 without losing capture', async () => {
    const raw = JSON.stringify({
      event: 'payment.captured',
      id: 'evt_retry_1',
      payload: { payment: { entity: { id: 'pay_r1', order_id: 'ord_r1', amount: 15000, currency: 'INR', status: 'captured' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, idempotent: false, payment_id: 'p1', order_id: 'o1', journal_id: 'j1' },
      error: null,
    });
    const inboxUpdate = vi.fn(() => ({ eq: vi.fn().mockResolvedValue({ error: null }) }));
    const from = vi.fn(() => ({
      insert: vi.fn().mockResolvedValue({ error: { code: '23505', message: 'duplicate key' } }),
      select: () => ({
        eq: () => ({
          eq: () => ({
            eq: () => ({
              maybeSingle: vi.fn().mockResolvedValue({ data: { processing_status: 'failed' }, error: null }),
            }),
          }),
        }),
      }),
      update: inboxUpdate,
    }));

    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_retry_1' },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ from, rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ captured: true, paymentId: 'p1' });
    expect(rpc).toHaveBeenCalledTimes(1);
    expect(inboxUpdate).toHaveBeenCalledWith(expect.objectContaining({ processing_status: 'processed' }));
  });

  it('skips RPC when duplicate event (23505) is already processed', async () => {
    const raw = JSON.stringify({
      event: 'payment.captured',
      id: 'evt_done_1',
      payload: { payment: { entity: { id: 'pay_d1', order_id: 'ord_d1', amount: 15000, currency: 'INR', status: 'captured' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const rpc = vi.fn();
    const from = vi.fn(() => ({
      insert: vi.fn().mockResolvedValue({ error: { code: '23505', message: 'duplicate key' } }),
      select: () => ({
        eq: () => ({
          eq: () => ({
            eq: () => ({
              maybeSingle: vi.fn().mockResolvedValue({ data: { processing_status: 'processed' }, error: null }),
            }),
          }),
        }),
      }),
    }));

    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_done_1' },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ from, rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ duplicate: true, acknowledged: true });
    expect(rpc).not.toHaveBeenCalled();
  });

  function makeDbClient(opts: { ownerUserId?: string; amountInr?: number }) {
    return {
      from: (table: string) => ({
        select: () => {
          if (table === 'orders') {
            return {
              eq: () => ({
                single: vi.fn().mockResolvedValue({
                  data: {
                    id: 'o-1',
                    status: 'pending_payment',
                    customers: { user_id: opts.ownerUserId ?? 'u-1' },
                  },
                  error: null,
                }),
              }),
            };
          }
          return {
            eq: () => ({
              eq: () => ({
                single: vi.fn().mockResolvedValue({
                  data: {
                    id: 'p-1',
                    order_id: 'o-1',
                    revision_id: null,
                    gateway_name: 'razorpay',
                    gateway_order_id: 'gw_ord_1',
                    amount_inr: opts.amountInr ?? 250,
                    currency: 'INR',
                    status: 'initiated',
                  },
                  error: null,
                }),
              }),
            }),
          };
        },
      }),
      rpc: vi.fn().mockResolvedValue({ data: { ok: true, idempotent: false }, error: null }),
    };
  }

  it('rejects wrong customer (403) and invalid signature (401)', async () => {
    const req = (sig: string) =>
      new Request('https://example.test/verify', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
        body: JSON.stringify({ orderId: 'o-1', gatewayOrderId: 'gw_ord_1', gatewayPaymentId: 'gw_pay_1', signature: sig }),
      });

    const r403 = await handleVerifyPaymentCallback(req('bad'), {
      getEnv: () => 'sec',
      authenticateUser: async () => ({ id: 'other-user' }),
      createAdminClient: () => makeDbClient({ ownerUserId: 'u-1' }) as never,
    });
    expect(r403.status).toBe(403);

    const r401 = await handleVerifyPaymentCallback(req('bad_sig'), {
      getEnv: (k) => (k === 'RAZORPAY_KEY_ID' ? 'k' : k === 'RAZORPAY_KEY_SECRET' ? 'sec' : undefined),
      authenticateUser: async () => ({ id: 'u-1' }),
      createAdminClient: () => makeDbClient({ ownerUserId: 'u-1' }) as never,
    });
    expect(r401.status).toBe(401);
  });

  it('reconciles valid callback with authoritative provider status before capture', async () => {
    const validSig = await computeHmacSha256Hex('gw_ord_1|gw_pay_1', 'sec');
    const db = makeDbClient({ ownerUserId: 'u-1', amountInr: 250 });
    const adapter = new RazorpayAdapter({
      keyId: 'k',
      keySecret: 'sec',
      fetchImpl: vi.fn().mockResolvedValue(
        new Response(
          JSON.stringify({ id: 'gw_pay_1', order_id: 'gw_ord_1', amount: 25000, currency: 'INR', status: 'captured', method: 'upi' }),
          { status: 200 },
        ),
      ),
    });

    const res = await handleVerifyPaymentCallback(
      new Request('https://example.test/verify', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
        body: JSON.stringify({ orderId: 'o-1', gatewayOrderId: 'gw_ord_1', gatewayPaymentId: 'gw_pay_1', signature: validSig }),
      }),
      {
        getEnv: (k) => (k === 'RAZORPAY_KEY_ID' ? 'k' : k === 'RAZORPAY_KEY_SECRET' ? 'sec' : undefined),
        authenticateUser: async () => ({ id: 'u-1' }),
        createAdminClient: () => db as never,
        createAdapter: () => adapter,
      },
    );
    expect(res.status).toBe(200);
    expect(db.rpc).toHaveBeenCalledWith(
      'process_payment_capture',
      expect.objectContaining({
        p_gateway_order_id: 'gw_ord_1',
        p_gateway_payment_id: 'gw_pay_1',
        p_amount_paise: 25000,
        p_currency: 'INR',
      }),
    );
  });

  it('rejects authorized/failed/created callback states and payment ID mismatch', async () => {
    const validSig = await computeHmacSha256Hex('gw_ord_1|gw_pay_1', 'sec');
    for (const status of ['authorized', 'failed', 'created', 'unknown']) {
      const db = makeDbClient({ ownerUserId: 'u-1', amountInr: 250 });
      const adapter = new RazorpayAdapter({
        keyId: 'k',
        keySecret: 'sec',
        fetchImpl: vi.fn().mockResolvedValue(
          new Response(
            JSON.stringify({ id: 'gw_pay_1', order_id: 'gw_ord_1', amount: 25000, currency: 'INR', status }),
            { status: 200 },
          ),
        ),
      });
      const res = await handleVerifyPaymentCallback(
        new Request('https://example.test/verify', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'o-1', gatewayOrderId: 'gw_ord_1', gatewayPaymentId: 'gw_pay_1', signature: validSig }),
        }),
        {
          getEnv: (k) => (k === 'RAZORPAY_KEY_ID' ? 'k' : k === 'RAZORPAY_KEY_SECRET' ? 'sec' : undefined),
          authenticateUser: async () => ({ id: 'u-1' }),
          createAdminClient: () => db as never,
          createAdapter: () => adapter,
        },
      );
      expect(res.status).toBe(202);
      expect(db.rpc).not.toHaveBeenCalled();
    }

    const dbMismatch = makeDbClient({ ownerUserId: 'u-1', amountInr: 250 });
    const mismatchAdapter = new RazorpayAdapter({
      keyId: 'k',
      keySecret: 'sec',
      fetchImpl: vi.fn().mockResolvedValue(
        new Response(
          JSON.stringify({ id: 'gw_pay_OTHER', order_id: 'gw_ord_1', amount: 25000, currency: 'INR', status: 'captured' }),
          { status: 200 },
        ),
      ),
    });
    const r409 = await handleVerifyPaymentCallback(
      new Request('https://example.test/verify', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
        body: JSON.stringify({ orderId: 'o-1', gatewayOrderId: 'gw_ord_1', gatewayPaymentId: 'gw_pay_1', signature: validSig }),
      }),
      {
        getEnv: (k) => (k === 'RAZORPAY_KEY_ID' ? 'k' : k === 'RAZORPAY_KEY_SECRET' ? 'sec' : undefined),
        authenticateUser: async () => ({ id: 'u-1' }),
        createAdminClient: () => dbMismatch as never,
        createAdapter: () => mismatchAdapter,
      },
    );
    expect(r409.status).toBe(409);
    expect(dbMismatch.rpc).not.toHaveBeenCalled();
  });

  it('marks payment.failed webhook as failed (500) when DB update fails (F13-P2-02)', async () => {
    const raw = JSON.stringify({
      event: 'payment.failed',
      id: 'evt_fail_db_err',
      payload: { payment: { entity: { id: 'pay_f1', order_id: 'ord_f1', amount: 12000, currency: 'INR', status: 'failed' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const inboxUpdate = vi.fn(() => ({ eq: vi.fn().mockResolvedValue({ error: null }) }));
    const from = vi.fn((table: string) => {
      if (table === 'payments') {
        return {
          update: vi.fn(() => ({
            eq: vi.fn(() => ({
              eq: vi.fn(() => ({
                in: vi.fn().mockResolvedValue({ error: { message: 'db write failed' } }),
              })),
            })),
          })),
        };
      }
      return {
        insert: vi.fn().mockResolvedValue({ error: null }),
        update: inboxUpdate,
      };
    });

    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_fail_db_err' },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ from, rpc: vi.fn() } as never),
      },
    );
    expect(res.status).toBe(500);
    expect(inboxUpdate).toHaveBeenCalledWith(expect.objectContaining({ processing_status: 'failed' }));
  });

  it('refunds-process honors RAZORPAY_KEY_SECRET fallback (F13-P1-11)', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, idempotent: false, refund_id: 'ref-1', status: 'completed' },
      error: null,
    });
    const from = vi.fn(() => ({
      select: () => ({
        eq: vi.fn().mockResolvedValue({ data: [{ role: 'finance_manager' }], error: null }),
      }),
    }));

    const res = await handleRefundsProcess(
      new Request('https://example.test/refunds', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
        body: JSON.stringify({ refundId: 'ref-1', gatewayRefundId: 'rfnd_123', complete: true }),
      }),
      {
        getEnv: (k) => (k === 'RAZORPAY_KEY_SECRET' ? 'rzp_test_secret' : undefined),
        authenticateUser: async () => ({ id: 'u-fin' }),
        createAdminClient: () => ({ from, rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(rpc).toHaveBeenCalledWith(
      'claim_and_record_refund',
      expect.objectContaining({ p_complete: true, p_gateway_refund_id: 'rfnd_123' }),
    );
  });
});

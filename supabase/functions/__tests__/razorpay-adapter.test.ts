import { describe, expect, it, vi } from 'vitest';
import {
  computeHmacSha256Hex,
  inrToPaise,
  sanitizeWebhookPayload,
} from '../_shared/payment-gateway';
import { RazorpayAdapter } from '../_shared/razorpay-adapter';
import { handlePaymentsWebhook } from '../payments-webhook/handler';

describe('Razorpay sandbox adapter & payment integrity', () => {
  it('converts INR amounts to exact integer paise', () => {
    expect(inrToPaise(199.99)).toBe(19999);
    expect(inrToPaise(10)).toBe(1000);
    expect(inrToPaise(0.01)).toBe(1);
    expect(() => inrToPaise(-5)).toThrow();
  });

  it('creates Razorpay order with injected fetch and exact paise', async () => {
    const fetchMock = vi.fn().mockResolvedValue(
      new Response(JSON.stringify({ id: 'order_test_1', amount: 25050, currency: 'INR', status: 'created' }), {
        status: 200,
      }),
    );
    const adapter = new RazorpayAdapter({
      keyId: 'rzp_test_placeholder',
      keySecret: 'secret_placeholder',
      fetchImpl: fetchMock,
    });
    const order = await adapter.createGatewayOrder({
      amountInr: 250.5,
      currency: 'INR',
      receipt: 'ORD-1001',
    });
    expect(order.gatewayOrderId).toBe('order_test_1');
    expect(order.amountPaise).toBe(25050);
    const body = JSON.parse(String(fetchMock.mock.calls[0][1]?.body));
    expect(body.amount).toBe(25050);
    expect(body.currency).toBe('INR');
  });

  it('rejects unconfigured credentials and suppresses raw provider error bodies', async () => {
    const unconfigured = new RazorpayAdapter({});
    await expect(
      unconfigured.createGatewayOrder({ amountInr: 100, currency: 'INR', receipt: 'R1' }),
    ).rejects.toThrow(/not configured/);

    const errAdapter = new RazorpayAdapter({
      keyId: 'k',
      keySecret: 's',
      fetchImpl: vi.fn().mockResolvedValue(new Response('SECRET_PROVIDER_DETAILS', { status: 502 })),
    });
    await expect(
      errAdapter.createGatewayOrder({ amountInr: 100, currency: 'INR', receipt: 'R1' }),
    ).rejects.toThrow('Payment gateway request failed (HTTP 502).');
  });

  it('handles request timeout safely', async () => {
    const slowFetch = vi.fn().mockImplementation(
      (_url, init) =>
        new Promise((_resolve, reject) => {
          init?.signal?.addEventListener('abort', () => {
            const e = new Error('aborted');
            e.name = 'AbortError';
            reject(e);
          });
        }),
    );
    const adapter = new RazorpayAdapter({ keyId: 'k', keySecret: 's', timeoutMs: 15, fetchImpl: slowFetch });
    await expect(
      adapter.createGatewayOrder({ amountInr: 100, currency: 'INR', receipt: 'R1' }),
    ).rejects.toThrow(/timed out/);
  });

  it('verifies payment and webhook signatures with constant-time HMAC', async () => {
    const adapter = new RazorpayAdapter({ keyId: 'k', keySecret: 'sec', webhookSecret: 'whsec' });
    const paySig = await computeHmacSha256Hex('ord_1|pay_1', 'sec');
    expect(
      await adapter.verifyPaymentSignature({ gatewayOrderId: 'ord_1', gatewayPaymentId: 'pay_1', signature: paySig }),
    ).toBe(true);
    expect(
      await adapter.verifyPaymentSignature({ gatewayOrderId: 'ord_2', gatewayPaymentId: 'pay_1', signature: paySig }),
    ).toBe(false);

    const raw = JSON.stringify({ event: 'payment.captured', id: 'evt_1' });
    const whSig = await computeHmacSha256Hex(raw, 'whsec');
    expect(await adapter.verifyWebhookSignature(raw, whSig)).toBe(true);
    expect(await adapter.verifyWebhookSignature(raw + ' ', whSig)).toBe(false);
  });

  it('sanitizes sensitive fields and keeps live refunds disabled', async () => {
    const cleaned = sanitizeWebhookPayload({
      id: 'pay_1',
      card: { last4: '4242' },
      vpa: 'user@upi',
      email: 'a@b.test',
      status: 'captured',
    });
    expect(cleaned).toEqual({ id: 'pay_1', status: 'captured' });

    const adapter = new RazorpayAdapter({ keyId: 'k', keySecret: 's' });
    const ref = await adapter.createRefund({ gatewayPaymentId: 'pay_1', amountPaise: 1000, idempotencyKey: 'r1' });
    expect(ref.supported).toBe(false);
  });

  it('acknowledges payment.failed webhooks without posting financial entries', async () => {
    const raw = JSON.stringify({
      event: 'payment.failed',
      payload: { payment: { entity: { id: 'pay_f1', order_id: 'ord_f1', amount: 5000, currency: 'INR', status: 'failed' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const rpc = vi.fn();
    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ acknowledged: true, event: 'payment.failed' });
    expect(rpc).not.toHaveBeenCalled();
  });

  it('persists webhook event before processing and acknowledges duplicate (23505)', async () => {
    const raw = JSON.stringify({
      event: 'payment.captured',
      id: 'evt_dup_1',
      payload: { payment: { entity: { id: 'pay_1', order_id: 'ord_1', amount: 5000, currency: 'INR', status: 'captured' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const rpc = vi.fn();
    const insert = vi.fn().mockResolvedValue({ error: { code: '23505', message: 'duplicate key' } });
    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_dup_1' },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ from: () => ({ insert }), rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ duplicate: true, acknowledged: true, eventId: 'evt_dup_1' });
    expect(insert).toHaveBeenCalledTimes(1);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('scopes payment.failed update strictly to initiated/authorized attempts', async () => {
    const raw = JSON.stringify({
      event: 'payment.failed',
      id: 'evt_fail_1',
      payload: { payment: { entity: { id: 'pay_f2', order_id: 'ord_f2', amount: 5000, currency: 'INR', status: 'failed' } } },
    });
    const sig = await computeHmacSha256Hex(raw, 'whsec');
    const inSpy = vi.fn().mockResolvedValue({ error: null });
    const inboxUpdateEq = vi.fn().mockResolvedValue({ error: null });
    const from = vi.fn((table: string) => {
      if (table === 'payment_webhook_events') {
        return {
          insert: vi.fn().mockResolvedValue({ error: null }),
          update: vi.fn(() => ({ eq: inboxUpdateEq })),
        };
      }
      return {
        update: vi.fn(() => ({
          eq: vi.fn(() => ({
            eq: vi.fn(() => ({ in: inSpy })),
          })),
        })),
      };
    });
    const res = await handlePaymentsWebhook(
      new Request('https://example.test/webhook', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_fail_1' },
        body: raw,
      }),
      {
        getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
        createAdminClient: () => ({ from, rpc: vi.fn() } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(inSpy).toHaveBeenCalledWith('status', ['initiated', 'authorized']);
    expect(inboxUpdateEq).toHaveBeenCalled();
  });
});

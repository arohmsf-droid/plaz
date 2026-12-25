import { describe, expect, it, vi } from 'vitest';
import { computeHmacSha256Hex } from '../_shared/payment-gateway';
import { handleRefundsProcess } from '../refunds-process/handler';
import { handlePaymentsCreateOrder } from '../payments-create-order/handler';
import { handlePaymentsWebhook } from '../payments-webhook/handler';
import { handlePaymentsRecoveryWorker } from '../payments-recovery-worker/handler';

describe('F12.14.2 — payment edge-case hardening & regression tests', () => {
  describe('Batch A: refunds-process secret fallback', () => {
    function makeRefundDeps(env: Record<string, string | undefined>) {
      const rpc = vi.fn().mockResolvedValue({
        data: { ok: true, idempotent: false, refund_id: 'ref-1', status: 'completed' },
        error: null,
      });
      const from = vi.fn(() => ({
        select: () => ({
          eq: vi.fn().mockResolvedValue({ data: [{ role: 'finance_manager' }], error: null }),
        }),
      }));
      return {
        rpc,
        deps: {
          getEnv: (k: string) => env[k],
          authenticateUser: async () => ({ id: 'u-fin' }),
          createAdminClient: () => ({ from, rpc } as never),
        },
      };
    }

    const req = () =>
      new Request('https://example.test/refunds', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
        body: JSON.stringify({ refundId: 'ref-1', gatewayRefundId: 'rfnd_123', complete: true }),
      });

    it.each([
      ['primary valid', { RAZORPAY_KEY_SECRET: 'rzp_sec' }, 200, true],
      ['primary empty, fallback valid', { RAZORPAY_KEY_SECRET: '', PAYMENT_GATEWAY_KEY_SECRET: 'gw_sec' }, 200, true],
      ['primary whitespace, fallback valid', { RAZORPAY_KEY_SECRET: '   ', PAYMENT_GATEWAY_KEY_SECRET: 'gw_sec' }, 200, true],
      ['both empty', { RAZORPAY_KEY_SECRET: '', PAYMENT_GATEWAY_KEY_SECRET: '' }, 202, false],
      ['both whitespace', { RAZORPAY_KEY_SECRET: '   ', PAYMENT_GATEWAY_KEY_SECRET: '\t\n ' }, 202, false],
      ['missing env vars', {}, 202, false],
    ])('%s', async (_label, env, expectedStatus, expectedComplete) => {
      const { deps, rpc } = makeRefundDeps(env);
      const res = await handleRefundsProcess(req(), deps);
      expect(res.status).toBe(expectedStatus);
      expect(rpc).toHaveBeenCalledWith(
        'claim_and_record_refund',
        expect.objectContaining({ p_complete: expectedComplete }),
      );
      const text = await res.text();
      expect(text).not.toContain('rzp_sec');
      expect(text).not.toContain('gw_sec');
    });
  });

  describe('Batch B: payments-create-order validation & idempotency retry recovery', () => {
    function makeCreateDeps(opts: {
      env?: Record<string, string | undefined>;
      attempt?: Record<string, unknown>;
      attemptError?: { message: string } | null;
      existingGatewayOrderId?: string | null;
      existingReadError?: { message: string } | null;
      updateError?: { message: string } | null;
      createGatewayOrder?: () => Promise<{
        provider: string;
        gatewayOrderId: string;
        amountPaise: number;
        currency: string;
        status: string;
      }>;
    }) {
      const createGatewayOrder = vi.fn(
        opts.createGatewayOrder ??
          (async () => ({
            provider: 'razorpay',
            gatewayOrderId: 'order_gw_123',
            amountPaise: 25000,
            currency: 'INR',
            status: 'created',
          })),
      );
      const rpc = vi.fn().mockResolvedValue({
        data:
          opts.attemptError
            ? null
            : (opts.attempt ?? {
                payment_id: 'pay-1',
                order_id: 'ord-1',
                revision_id: null,
                amount_inr: 250,
                status: 'initiated',
                idempotent: false,
              }),
        error: opts.attemptError ?? null,
      });
      const from = vi.fn((table: string) => {
        if (table === 'orders') {
          return {
            select: () => ({
              eq: () => ({
                single: vi.fn().mockResolvedValue({
                  data: {
                    id: 'ord-1',
                    order_number: 'PLZ-0001',
                    customer_id: 'cust-1',
                    status: 'pending_payment',
                    customers: { user_id: 'u-1' },
                  },
                  error: null,
                }),
              }),
            }),
          };
        }
        return {
          select: () => ({
            eq: () => ({
              maybeSingle: vi.fn().mockResolvedValue({
                data: opts.existingReadError ? null : { gateway_order_id: opts.existingGatewayOrderId ?? null },
                error: opts.existingReadError ?? null,
              }),
            }),
          }),
          update: () => ({
            eq: vi.fn().mockResolvedValue({ error: opts.updateError ?? null }),
          }),
        };
      });
      const env = opts.env ?? {
        RAZORPAY_KEY_ID: 'rzp_test_key',
        RAZORPAY_KEY_SECRET: 'rzp_test_secret',
      };
      return {
        createGatewayOrder,
        rpc,
        deps: {
          getEnv: (k: string) => env[k],
          authenticateUser: async () => ({ id: 'u-1' }),
          createAdminClient: () => ({ from, rpc } as never),
          createAdapter: ({ keyId, keySecret }: { keyId: string; keySecret: string }) => ({
            providerName: 'razorpay',
            configured: Boolean(keyId && keySecret),
            createGatewayOrder,
            verifyPaymentSignature: async () => false,
            verifyWebhookSignature: async () => false,
            fetchPaymentStatus: async () => {
              throw new Error('unused');
            },
            fetchGatewayOrder: async () => {
              throw new Error('unused');
            },
            createRefund: async () => ({ supported: false }),
            normalizeWebhookEvent: () => {
              throw new Error('unused');
            },
          }),
        },
      };
    }

    it('rejects missing, short, invalid idempotencyKey and malformed JSON (400)', async () => {
      const { deps } = makeCreateDeps({});
      const badBodies = [
        '{bad',
        JSON.stringify({ orderId: 'ord-1' }),
        JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'short' }),
        JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'bad key with spaces!' }),
      ];
      for (const body of badBodies) {
        const res = await handlePaymentsCreateOrder(
          new Request('https://example.test/create', {
            method: 'POST',
            headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
            body,
          }),
          deps,
        );
        expect(res.status).toBe(400);
      }
    });

    it('returns 500 when persisting gateway_order_id fails after gateway creation', async () => {
      const { deps, createGatewayOrder } = makeCreateDeps({
        updateError: { message: 'write timeout' },
      });
      const res = await handlePaymentsCreateOrder(
        new Request('https://example.test/create', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'idem_key_12345' }),
        }),
        deps,
      );
      expect(res.status).toBe(500);
      expect(createGatewayOrder).toHaveBeenCalledTimes(1);
    });

    it('returns persisted gateway_order_id on idempotent retry without creating duplicate order', async () => {
      const { deps, createGatewayOrder } = makeCreateDeps({
        attempt: {
          payment_id: 'pay-1',
          order_id: 'ord-1',
          revision_id: null,
          amount_inr: 250,
          status: 'initiated',
          idempotent: true,
        },
        existingGatewayOrderId: 'order_gw_existing',
      });
      const res = await handlePaymentsCreateOrder(
        new Request('https://example.test/create', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'idem_key_12345' }),
        }),
        deps,
      );
      expect(res.status).toBe(200);
      const body = (await res.json()) as { payment: { gateway_order_id: string } };
      expect(body.payment.gateway_order_id).toBe('order_gw_existing');
      expect(createGatewayOrder).not.toHaveBeenCalled();
    });

    it('fails closed with 503 on idempotent retry when gateway_order_id is NULL', async () => {
      const { deps, createGatewayOrder } = makeCreateDeps({
        attempt: {
          payment_id: 'pay-1',
          order_id: 'ord-1',
          revision_id: null,
          amount_inr: 250,
          status: 'initiated',
          idempotent: true,
        },
        existingGatewayOrderId: null,
      });
      const res = await handlePaymentsCreateOrder(
        new Request('https://example.test/create', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'idem_key_12345' }),
        }),
        deps,
      );
      expect(res.status).toBe(503);
      expect(await res.json()).toMatchObject({ reconciliationRequired: true, paymentId: 'pay-1' });
      expect(createGatewayOrder).not.toHaveBeenCalled();
    });

    it('returns 409 when concurrent active attempt hits DB unique guard', async () => {
      const { deps, createGatewayOrder } = makeCreateDeps({
        attemptError: { message: 'An active payment attempt already exists for this order.' },
      });
      const res = await handlePaymentsCreateOrder(
        new Request('https://example.test/create', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'idem_other_key_99' }),
        }),
        deps,
      );
      expect(res.status).toBe(409);
      expect(createGatewayOrder).not.toHaveBeenCalled();
    });

    it('uses trimmed fallback env vars safely for keyId and keySecret', async () => {
      const { deps } = makeCreateDeps({
        env: {
          RAZORPAY_KEY_ID: '   ',
          PAYMENT_GATEWAY_KEY_ID: 'gw_key_1',
          RAZORPAY_KEY_SECRET: '',
          PAYMENT_GATEWAY_KEY_SECRET: 'gw_secret_1',
        },
      });
      const res = await handlePaymentsCreateOrder(
        new Request('https://example.test/create', {
          method: 'POST',
          headers: { Authorization: 'Bearer tok', 'Content-Type': 'application/json' },
          body: JSON.stringify({ orderId: 'ord-1', idempotencyKey: 'idem_fallback_01' }),
        }),
        deps,
      );
      expect(res.status).toBe(200);
      const body = (await res.json()) as { gatewayConfigured: boolean; publicKeyId: string };
      expect(body.gatewayConfigured).toBe(true);
      expect(body.publicKeyId).toBe('gw_key_1');
      expect(JSON.stringify(body)).not.toContain('gw_secret_1');
    });
  });

  describe('Batch C: payments-webhook inbox finalization hardening', () => {
    it('returns 500 when markInboxStatus("processed") fails after payment.failed update', async () => {
      const raw = JSON.stringify({
        event: 'payment.failed',
        id: 'evt_inbox_err_1',
        payload: { payment: { entity: { id: 'pay_f', order_id: 'ord_f', amount: 1000, currency: 'INR', status: 'failed' } } },
      });
      const sig = await computeHmacSha256Hex(raw, 'whsec');
      const from = vi.fn((table: string) => {
        if (table === 'payments') {
          return {
            update: () => ({
              eq: () => ({ eq: () => ({ in: vi.fn().mockResolvedValue({ error: null }) }) }),
            }),
          };
        }
        return {
          insert: vi.fn().mockResolvedValue({ error: null }),
          update: () => ({ eq: vi.fn().mockResolvedValue({ error: { message: 'inbox write failed' } }) }),
        };
      });

      const res = await handlePaymentsWebhook(
        new Request('https://example.test/webhook', {
          method: 'POST',
          headers: { 'x-razorpay-signature': sig, 'x-razorpay-event-id': 'evt_inbox_err_1' },
          body: raw,
        }),
        {
          getEnv: (k) => (k === 'PAYMENT_GATEWAY_WEBHOOK_SECRET' ? 'whsec' : undefined),
          createAdminClient: () => ({ from, rpc: vi.fn() } as never),
        },
      );
      expect(res.status).toBe(500);
    });
  });

  describe('Batch D: payments-recovery-worker completion RPC & stale lease handling', () => {
    it('counts stale_or_invalid_lease and completion RPC errors distinctly from processed', async () => {
      const rpc = vi.fn((fn: string, args?: Record<string, unknown>) => {
        if (fn === 'expire_stale_payment_attempts') return Promise.resolve({ data: { expired_count: 0 }, error: null });
        if (fn === 'claim_retryable_webhook_events') {
          return Promise.resolve({
            data: [
              {
                event_id: 'ev-stale',
                lease_token: 'tok-stale',
                gateway_name: 'razorpay',
                gateway_event_id: 'evt_stale',
                event_type: 'payment.captured',
                payload_sanitized: {
                  payload: { payment: { entity: { id: 'p1', order_id: 'o1', amount: 5000, currency: 'INR', status: 'captured' } } },
                },
              },
              {
                event_id: 'ev-rpc-err',
                lease_token: 'tok-err',
                gateway_name: 'razorpay',
                gateway_event_id: 'evt_err',
                event_type: 'payment.captured',
                payload_sanitized: {
                  payload: { payment: { entity: { id: 'p2', order_id: 'o2', amount: 5000, currency: 'INR', status: 'captured' } } },
                },
              },
              {
                event_id: 'ev-ok',
                lease_token: 'tok-ok',
                gateway_name: 'razorpay',
                gateway_event_id: 'evt_ok',
                event_type: 'payment.captured',
                payload_sanitized: {
                  payload: { payment: { entity: { id: 'p3', order_id: 'o3', amount: 5000, currency: 'INR', status: 'captured' } } },
                },
              },
            ],
            error: null,
          });
        }
        if (fn === 'process_payment_capture') return Promise.resolve({ data: { ok: true }, error: null });
        if (fn === 'complete_webhook_event_attempt') {
          if (args?.p_event_id === 'ev-stale') {
            return Promise.resolve({ data: { ok: false, reason: 'stale_or_invalid_lease' }, error: null });
          }
          if (args?.p_event_id === 'ev-rpc-err') {
            return Promise.resolve({ data: null, error: { message: 'completion timeout' } });
          }
          return Promise.resolve({ data: { ok: true, status: 'processed' }, error: null });
        }
        return Promise.resolve({ data: null, error: null });
      });

      const res = await handlePaymentsRecoveryWorker(
        new Request('https://example.test/worker', {
          method: 'POST',
          headers: { 'x-cron-secret': 'super-cron' },
        }),
        {
          getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
          createAdminClient: () => ({ rpc } as never),
        },
      );
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({
        ok: true,
        expiredPayments: 0,
        claimedEvents: 3,
        processed: 1,
        ignored: 0,
        failed: 1,
        deadLettered: 0,
        staleLeases: 1,
      });
    });
  });
});

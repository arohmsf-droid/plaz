import { describe, expect, it, vi } from 'vitest';
import { handlePaymentsRecoveryWorker } from '../payments-recovery-worker/handler';

describe('Batch F4 — payments-recovery-worker', () => {
  it('rejects unauthenticated requests (401)', async () => {
    const res = await handlePaymentsRecoveryWorker(
      new Request('https://example.test/worker', { method: 'POST' }),
      {
        getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
        createAdminClient: () => ({ rpc: vi.fn() } as never),
      },
    );
    expect(res.status).toBe(401);
  });

  it('runs stale expiry, replays captured event, and tracks dead-lettered failure', async () => {
    const rpc = vi.fn((fn: string, args?: Record<string, unknown>) => {
      if (fn === 'expire_stale_payment_attempts') {
        return Promise.resolve({ data: { expired_count: 2 }, error: null });
      }
      if (fn === 'claim_retryable_webhook_events') {
        return Promise.resolve({
          data: [
            {
              event_id: 'ev-ok',
              lease_token: 'tok-1',
              gateway_name: 'razorpay',
              gateway_event_id: 'evt_1',
              event_type: 'payment.captured',
              payload_sanitized: {
                payload: { payment: { entity: { id: 'p1', order_id: 'o1', amount: 15000, currency: 'INR', status: 'captured' } } },
              },
            },
            {
              event_id: 'ev-bad',
              lease_token: 'tok-2',
              gateway_name: 'razorpay',
              gateway_event_id: 'evt_2',
              event_type: 'payment.captured',
              payload_sanitized: {},
            },
          ],
          error: null,
        });
      }
      if (fn === 'process_payment_capture') {
        return Promise.resolve({ data: { ok: true, idempotent: true }, error: null });
      }
      if (fn === 'complete_webhook_event_attempt') {
        return Promise.resolve({
          data: { status: args?.p_event_id === 'ev-bad' ? 'dead_letter' : 'processed' },
          error: null,
        });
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
      expiredPayments: 2,
      claimedEvents: 2,
      processed: 1,
      ignored: 0,
      failed: 0,
      deadLettered: 1,
      staleLeases: 0,
    });
    expect(rpc).toHaveBeenCalledWith('complete_webhook_event_attempt', expect.objectContaining({ p_lease_token: 'tok-1', p_outcome: 'processed' }));
    expect(rpc).toHaveBeenCalledWith('complete_webhook_event_attempt', expect.objectContaining({ p_lease_token: 'tok-2', p_outcome: 'failed' }));
  });

  it('replays payment.failed safely without overwriting captured payments', async () => {
    const inSpy = vi.fn().mockResolvedValue({ error: null });
    const rpc = vi.fn((fn: string) => {
      if (fn === 'expire_stale_payment_attempts') return Promise.resolve({ data: { expired_count: 0 }, error: null });
      if (fn === 'claim_retryable_webhook_events') {
        return Promise.resolve({
          data: [
            {
              event_id: 'ev-fail',
              lease_token: 'tok-fail',
              gateway_name: 'razorpay',
              gateway_event_id: 'evt_fail_1',
              event_type: 'payment.failed',
              payload_sanitized: {
                payload: { payment: { entity: { id: 'p-f', order_id: 'o-f', amount: 5000, currency: 'INR', status: 'failed' } } },
              },
            },
          ],
          error: null,
        });
      }
      if (fn === 'complete_webhook_event_attempt') return Promise.resolve({ data: { status: 'processed' }, error: null });
      return Promise.resolve({ data: null, error: null });
    });
    const from = vi.fn(() => ({
      update: vi.fn(() => ({ eq: vi.fn(() => ({ eq: vi.fn(() => ({ in: inSpy })) })) })),
    }));

    const res = await handlePaymentsRecoveryWorker(
      new Request('https://example.test/worker', {
        method: 'POST',
        headers: { 'x-cron-secret': 'super-cron' },
      }),
      {
        getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
        createAdminClient: () => ({ from, rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ processed: 1, ignored: 0 });
    expect(inSpy).toHaveBeenCalledWith('status', ['initiated', 'authorized']);
  });

  it('marks payment.failed event as failed (not processed) when DB update fails (F13-P2-02)', async () => {
    const rpc = vi.fn((fn: string) => {
      if (fn === 'expire_stale_payment_attempts') return Promise.resolve({ data: { expired_count: 0 }, error: null });
      if (fn === 'claim_retryable_webhook_events') {
        return Promise.resolve({
          data: [
            {
              event_id: 'ev-fail-err',
              lease_token: 'tok-fail-err',
              gateway_name: 'razorpay',
              gateway_event_id: 'evt_fail_err_1',
              event_type: 'payment.failed',
              payload_sanitized: {
                payload: { payment: { entity: { id: 'p-f2', order_id: 'o-f2', amount: 5000, currency: 'INR', status: 'failed' } } },
              },
            },
          ],
          error: null,
        });
      }
      if (fn === 'complete_webhook_event_attempt') return Promise.resolve({ data: { status: 'failed' }, error: null });
      return Promise.resolve({ data: null, error: null });
    });
    const from = vi.fn(() => ({
      update: vi.fn(() => ({
        eq: vi.fn(() => ({
          eq: vi.fn(() => ({
            in: vi.fn().mockResolvedValue({ error: { message: 'transient write error' } }),
          })),
        })),
      })),
    }));

    const res = await handlePaymentsRecoveryWorker(
      new Request('https://example.test/worker', {
        method: 'POST',
        headers: { 'x-cron-secret': 'super-cron' },
      }),
      {
        getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
        createAdminClient: () => ({ from, rpc } as never),
      },
    );
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ processed: 0, failed: 1, deadLettered: 0 });
    expect(rpc).toHaveBeenCalledWith(
      'complete_webhook_event_attempt',
      expect.objectContaining({ p_event_id: 'ev-fail-err', p_outcome: 'failed' }),
    );
  });

  it('accepts Authorization: Bearer CRON_SECRET and rejects invalid Bearer secret (F13-P2-03)', async () => {
    const rpc = vi.fn((fn: string) => {
      if (fn === 'expire_stale_payment_attempts') return Promise.resolve({ data: { expired_count: 0 }, error: null });
      if (fn === 'claim_retryable_webhook_events') return Promise.resolve({ data: [], error: null });
      return Promise.resolve({ data: null, error: null });
    });

    const bad = await handlePaymentsRecoveryWorker(
      new Request('https://example.test/worker', {
        method: 'POST',
        headers: { Authorization: 'Bearer wrong-secret' },
      }),
      {
        getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
        createAdminClient: () => ({ rpc } as never),
      },
    );
    expect(bad.status).toBe(401);

    const ok = await handlePaymentsRecoveryWorker(
      new Request('https://example.test/worker', {
        method: 'POST',
        headers: { Authorization: 'Bearer super-cron' },
      }),
      {
        getEnv: (k) => (k === 'CRON_SECRET' ? 'super-cron' : undefined),
        createAdminClient: () => ({ rpc } as never),
      },
    );
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ ok: true, expiredPayments: 0, claimedEvents: 0 });
  });
});

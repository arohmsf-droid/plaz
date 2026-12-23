import { createHmac } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import type { AdminClientLike, BackgroundJobRow, QueryBuilder, QueryResult } from '../_shared/types.ts';
import { maskRecipient, resolveNotificationAdapter } from '../_shared/notification-adapters.ts';
import { handlePaymentsWebhook } from '../payments-webhook/handler.ts';
import { handleRefundsProcess } from '../refunds-process/handler.ts';
import { handleSettlementsGenerate } from '../settlements-generate/handler.ts';
import {
  ALLOWED_ERASURE_TABLES,
  handleMediaLegalEraseWorker,
} from '../media-legal-erase-worker/handler.ts';
import {
  buildExpiryDedupKey,
  computeWarningBucket,
  handleVerificationExpiryAlerts,
} from '../verification-expiry-alerts/handler.ts';
import { handleNotificationsDispatch } from '../notifications-dispatch/handler.ts';

function sign(body: string, secret: string): string {
  return createHmac('sha256', secret).update(body).digest('hex');
}

function makeBuilder(
  resolveResult: (op: string, payload: unknown, filters: Record<string, unknown>, opts?: { count?: string; head?: boolean }) => QueryResult<unknown>,
): QueryBuilder {
  let op = 'select';
  let payload: unknown = null;
  let opts: { count?: string; head?: boolean } | undefined;
  const filters: Record<string, unknown> = {};

  const qb: QueryBuilder = {
    select(_cols?: string, o?: { count?: 'exact' | 'planned' | 'estimated'; head?: boolean }) {
      opts = o;
      return qb;
    },
    insert(values: unknown) {
      op = 'insert';
      payload = values;
      return qb;
    },
    update(values: unknown) {
      op = 'update';
      payload = values;
      return qb;
    },
    eq(col: string, val: unknown) {
      filters[`eq:${col}`] = val;
      return qb;
    },
    in(col: string, vals: unknown[]) {
      filters[`in:${col}`] = vals;
      return qb;
    },
    lte(col: string, val: unknown) {
      filters[`lte:${col}`] = val;
      return qb;
    },
    limit(n: number) {
      filters.limit = n;
      return qb;
    },
    async single() {
      return resolveResult(op, payload, filters, opts) as QueryResult<Record<string, unknown>>;
    },
    then(onfulfilled, onrejected) {
      return Promise.resolve(
        resolveResult(op, payload, filters, opts) as QueryResult<Record<string, unknown>[]>,
      ).then(onfulfilled, onrejected);
    },
  };
  return qb;
}

function makeEnv(map: Record<string, string | undefined>) {
  return (k: string) => map[k];
}

// =============================================================================
// 1. payments-webhook
// =============================================================================
describe('payments-webhook handler', () => {
  const secret = 'test_webhook_secret_only';

  it('rejects non-POST, missing secret, invalid signature, and malformed payloads', async () => {
    const rpc = vi.fn();
    const client = { rpc, from: vi.fn(), storage: { from: vi.fn() } } as unknown as AdminClientLike;

    const rGet = await handlePaymentsWebhook(new Request('http://localhost/w', { method: 'GET' }), {
      getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }),
      createAdminClient: () => client,
    });
    expect(rGet.status).toBe(405);

    const rNoSec = await handlePaymentsWebhook(
      new Request('http://localhost/w', { method: 'POST', body: '{}' }),
      { getEnv: makeEnv({}), createAdminClient: () => client },
    );
    expect(rNoSec.status).toBe(500);

    const rBadSig = await handlePaymentsWebhook(
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': 'deadbeef' },
        body: '{}',
      }),
      { getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }), createAdminClient: () => client },
    );
    expect(rBadSig.status).toBe(401);

    const badAmtBody = JSON.stringify({
      event: 'payment.captured',
      payload: { payment: { entity: { id: 'pay_1', order_id: 'ord_1', amount: 12.5 } } },
    });
    const rBadAmt = await handlePaymentsWebhook(
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sign(badAmtBody, secret) },
        body: badAmtBody,
      }),
      { getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }), createAdminClient: () => client },
    );
    expect(rBadAmt.status).toBe(400);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('ignores non-capture events and calls process_payment_capture without direct table writes', async () => {
    const fromSpy = vi.fn();
    const rpc = vi
      .fn()
      .mockResolvedValueOnce({
        data: {
          ok: true,
          idempotent: false,
          payment_id: 'p-1',
          order_id: 'o-1',
          journal_id: 'j-1',
          exception_oversold: false,
        },
        error: null,
      })
      .mockResolvedValueOnce({
        data: { ok: true, idempotent: true, payment_id: 'p-1', order_id: 'o-1' },
        error: null,
      });

    const client = { rpc, from: fromSpy, storage: { from: vi.fn() } } as unknown as AdminClientLike;
    const ignoredBody = JSON.stringify({ event: 'order.paid' });
    const rIgn = await handlePaymentsWebhook(
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sign(ignoredBody, secret) },
        body: ignoredBody,
      }),
      { getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }), createAdminClient: () => client },
    );
    expect(rIgn.status).toBe(200);
    expect(await rIgn.json()).toEqual({ ignored: true, event: 'order.paid' });

    const capBody = JSON.stringify({
      event: 'payment.captured',
      payload: {
        payment: {
          entity: { id: 'pay_1', order_id: 'ord_1', amount: 50000, currency: 'INR', method: 'upi', status: 'captured' },
        },
      },
    });
    const req = () =>
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sign(capBody, secret) },
        body: capBody,
      });

    const r1 = await handlePaymentsWebhook(req(), {
      getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret, PAYMENT_GATEWAY_NAME: 'razorpay' }),
      createAdminClient: () => client,
    });
    expect(r1.status).toBe(200);
    expect(await r1.json()).toMatchObject({ captured: true, paymentId: 'p-1', journalId: 'j-1' });
    expect(rpc).toHaveBeenCalledWith('process_payment_capture', expect.objectContaining({
      p_gateway_name: 'razorpay',
      p_gateway_order_id: 'ord_1',
      p_gateway_payment_id: 'pay_1',
      p_amount_paise: 50000,
      p_currency: 'INR',
    }));

    // Duplicate replay
    const r2 = await handlePaymentsWebhook(req(), {
      getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }),
      createAdminClient: () => client,
    });
    expect(r2.status).toBe(200);
    expect(await r2.json()).toEqual({ idempotent: true, paymentId: 'p-1', orderId: 'o-1' });
    // F1/F2: webhook inbox writes strictly to payment_webhook_events; zero direct writes to payments/orders/ledger
    const tables = fromSpy.mock.calls.map((c) => c[0]);
    expect(tables.every((t) => t === 'payment_webhook_events')).toBe(true);
  });

  it('maps mismatch to 409 and unknown payment to 404', async () => {
    const body = JSON.stringify({
      event: 'payment.captured',
      payload: { payment: { entity: { id: 'pay_2', order_id: 'ord_2', amount: 100 } } },
    });
    const mk = (rpcRes: QueryResult<unknown>) =>
      ({ rpc: vi.fn().mockResolvedValue(rpcRes), from: vi.fn(), storage: { from: vi.fn() } }) as unknown as AdminClientLike;

    const r409 = await handlePaymentsWebhook(
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sign(body, secret) },
        body,
      }),
      {
        getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }),
        createAdminClient: () => mk({ data: null, error: { message: 'Amount mismatch: expected 50000 paise' } }),
      },
    );
    expect(r409.status).toBe(409);

    const r404 = await handlePaymentsWebhook(
      new Request('http://localhost/w', {
        method: 'POST',
        headers: { 'x-razorpay-signature': sign(body, secret) },
        body,
      }),
      {
        getEnv: makeEnv({ PAYMENT_GATEWAY_WEBHOOK_SECRET: secret }),
        createAdminClient: () => mk({ data: { ok: false, found: false, reason: 'payment_not_found' }, error: null }),
      },
    );
    expect(r404.status).toBe(404);
  });
});

// =============================================================================
// 2. refunds-process
// =============================================================================
describe('refunds-process handler', () => {
  const makeRoleClient = (roles: string[], rpc: ReturnType<typeof vi.fn>, tablesTouched: string[]) =>
    ({
      rpc,
      from: (table: string) => {
        tablesTouched.push(table);
        return makeBuilder(() => ({ data: roles.map((role) => ({ role })), error: null }));
      },
      storage: { from: vi.fn() },
    }) as unknown as AdminClientLike;

  it('enforces auth & finance role, queues without gateway secret, and never writes ledger directly', async () => {
    const tables: string[] = [];
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true, refund_id: 'r-1', status: 'processing' }, error: null });

    const r401 = await handleRefundsProcess(
      new Request('http://localhost/r', { method: 'POST', body: JSON.stringify({ refundId: 'r-1' }) }),
      { getEnv: makeEnv({}), createAdminClient: () => makeRoleClient([], rpc, tables), authenticateUser: async () => null },
    );
    expect(r401.status).toBe(401);

    const r403 = await handleRefundsProcess(
      new Request('http://localhost/r', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({ refundId: 'r-1' }),
      }),
      { getEnv: makeEnv({}), createAdminClient: () => makeRoleClient(['customer'], rpc, tables), authenticateUser: async () => ({ id: 'u-1' }) },
    );
    expect(r403.status).toBe(403);

    const r202 = await handleRefundsProcess(
      new Request('http://localhost/r', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({ refundId: 'r-1' }),
      }),
      { getEnv: makeEnv({}), createAdminClient: () => makeRoleClient(['finance_manager'], rpc, tables), authenticateUser: async () => ({ id: 'u-fin' }) },
    );
    expect(r202.status).toBe(202);
    expect(rpc).toHaveBeenCalledWith('claim_and_record_refund', {
      p_refund_id: 'r-1',
      p_gateway_refund_id: null,
      p_complete: false,
      p_actor_user_id: 'u-fin',
    });
    expect(tables).not.toContain('financial_ledger_entries');
    expect(tables).not.toContain('refunds');
  });

  it('completes confirmed refunds and maps over-refund/non-approved errors to 409', async () => {
    const rpcOk = vi.fn().mockResolvedValue({ data: { ok: true, refund_id: 'r-2', status: 'completed' }, error: null });
    const r200 = await handleRefundsProcess(
      new Request('http://localhost/r', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({ refundId: 'r-2', gatewayRefundId: 'rfnd_99', complete: true }),
      }),
      {
        getEnv: makeEnv({ PAYMENT_GATEWAY_KEY_SECRET: 'configured_test_key' }),
        createAdminClient: () => makeRoleClient(['admin'], rpcOk, []),
        authenticateUser: async () => ({ id: 'u-admin' }),
      },
    );
    expect(r200.status).toBe(200);
    expect(rpcOk).toHaveBeenCalledWith('claim_and_record_refund', expect.objectContaining({ p_complete: true, p_gateway_refund_id: 'rfnd_99' }));

    const rpcErr = vi.fn().mockResolvedValue({ data: null, error: { message: 'Refund exceeds remaining refundable balance.' } });
    const r409 = await handleRefundsProcess(
      new Request('http://localhost/r', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({ refundId: 'r-3' }),
      }),
      {
        getEnv: makeEnv({}),
        createAdminClient: () => makeRoleClient(['finance_manager'], rpcErr, []),
        authenticateUser: async () => ({ id: 'u-fin' }),
      },
    );
    expect(r409.status).toBe(409);
  });
});

// =============================================================================
// 3. settlements-generate
// =============================================================================
describe('settlements-generate handler', () => {
  it('validates dates & roles, delegates to generate_seller_settlement, and preserves negative on_hold', async () => {
    const tables: string[] = [];
    const rpc = vi.fn().mockResolvedValue({
      data: {
        settlement_id: 's-1',
        settlement_number: 'STL-20261222-ABCD1234',
        items_included: 2,
        gross_order_value_inr: 100,
        refunds_deducted_inr: 250,
        net_payout_inr: -150,
        status: 'on_hold',
        hold_reason: 'negative_net_payout_manual_finance_review',
        auto_carry_forward: false,
        auto_bank_debit: false,
      },
      error: null,
    });
    const client = {
      rpc,
      from: (table: string) => {
        tables.push(table);
        return makeBuilder(() => ({ data: [{ role: 'finance_manager' }], error: null }));
      },
      storage: { from: vi.fn() },
    } as unknown as AdminClientLike;

    const rBad = await handleSettlementsGenerate(
      new Request('http://localhost/s', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({ sellerId: 'sel-1', periodStart: '2026-12-22', periodEnd: '2026-12-01' }),
      }),
      { createAdminClient: () => client, authenticateUser: async () => ({ id: 'u-fin' }) },
    );
    expect(rBad.status).toBe(400);

    const r201 = await handleSettlementsGenerate(
      new Request('http://localhost/s', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: JSON.stringify({
          sellerId: 'sel-1',
          periodStart: '2026-12-01',
          periodEnd: '2026-12-22',
          extraRefundsInr: 150,
        }),
      }),
      { createAdminClient: () => client, authenticateUser: async () => ({ id: 'u-fin' }) },
    );
    expect(r201.status).toBe(201);
    expect(r201.headers.get('Access-Control-Allow-Origin')).toBe('*');
    expect(rBad.headers.get('Access-Control-Allow-Origin')).toBe('*');
    const body = await r201.json();
    expect(body.lineItemsCount).toBe(2);
    expect(body.settlement.status).toBe('on_hold');
    expect(body.settlement.auto_carry_forward).toBe(false);
    expect(body.settlement.auto_bank_debit).toBe(false);
    expect(tables).not.toContain('seller_settlements');
    expect(tables).not.toContain('settlement_items');
  });

  it('handles OPTIONS CORS preflight and attaches CORS headers on 401/403/405', async () => {
    const client = {
      rpc: vi.fn(),
      from: () => makeBuilder(() => ({ data: [{ role: 'customer' }], error: null })),
      storage: { from: vi.fn() },
    } as unknown as AdminClientLike;

    const rOpt = await handleSettlementsGenerate(
      new Request('http://localhost/s', { method: 'OPTIONS' }),
      { createAdminClient: () => client, authenticateUser: async () => null },
    );
    expect(rOpt.status).toBe(200);
    expect(rOpt.headers.get('Access-Control-Allow-Origin')).toBe('*');
    expect(rOpt.headers.get('Access-Control-Allow-Methods')).toContain('OPTIONS');

    const r401 = await handleSettlementsGenerate(
      new Request('http://localhost/s', { method: 'POST', body: '{}' }),
      { createAdminClient: () => client, authenticateUser: async () => null },
    );
    expect(r401.status).toBe(401);
    expect(r401.headers.get('Access-Control-Allow-Origin')).toBe('*');

    const r403 = await handleSettlementsGenerate(
      new Request('http://localhost/s', {
        method: 'POST',
        headers: { Authorization: 'Bearer tok' },
        body: '{}',
      }),
      { createAdminClient: () => client, authenticateUser: async () => ({ id: 'u-cust' }) },
    );
    expect(r403.status).toBe(403);
    expect(r403.headers.get('Access-Control-Allow-Origin')).toBe('*');

    const r405 = await handleSettlementsGenerate(
      new Request('http://localhost/s', { method: 'GET' }),
      { createAdminClient: () => client, authenticateUser: async () => null },
    );
    expect(r405.status).toBe(405);
    expect(r405.headers.get('Access-Control-Allow-Origin')).toBe('*');
  });
});

// =============================================================================
// 4. media-legal-erase-worker
// =============================================================================
describe('media-legal-erase-worker handler', () => {
  it('includes product_images and order_evidence in allowlist', () => {
    expect(ALLOWED_ERASURE_TABLES).toContain('product_images');
    expect(ALLOWED_ERASURE_TABLES).toContain('order_evidence');
    expect(ALLOWED_ERASURE_TABLES).toHaveLength(7);
  });

  it('claims via claim_background_jobs, handles partial failure, retries without double-incrementing attempts, and stamps erased_at', async () => {
    const jobUpdates: Array<{ id: string; patch: Record<string, unknown> }> = [];
    const stampedTables: string[] = [];
    const audits: Array<Record<string, unknown>> = [];

    const jobs: BackgroundJobRow[] = [
      {
        id: 'job-img',
        job_type: 'storage_legal_erase',
        status: 'running',
        attempts: 1, // Already incremented by claim_background_jobs
        max_attempts: 3,
        payload_json: { table: 'product_images', id: 'img-1', bucket: 'product-images', path: 'p/img-1.jpg', order_ref: 'ORD-1' },
      },
      {
        id: 'job-oe-fail',
        job_type: 'storage_legal_erase',
        status: 'running',
        attempts: 2,
        max_attempts: 3,
        payload_json: { table: 'order_evidence', id: 'oe-1', bucket: 'order-evidence', path: 'o/oe-1.jpg', order_ref: 'ORD-2' },
      },
      {
        id: 'job-bad',
        job_type: 'storage_legal_erase',
        status: 'running',
        attempts: 1,
        max_attempts: 3,
        payload_json: { table: 'orders', id: 'bad-1', bucket: 'order-evidence', path: '../escape.jpg' },
      },
    ];

    const rpc = vi.fn().mockResolvedValue({ data: jobs, error: null });
    const remove = vi.fn().mockImplementation(async (paths: string[]) =>
      paths[0] === 'o/oe-1.jpg' ? { data: null, error: { message: 'Storage 503' } } : { data: [], error: null },
    );
    const client = {
      rpc,
      storage: { from: () => ({ remove }) },
      from: (table: string) =>
        makeBuilder((op, payload, filters, opts) => {
          if (table === 'background_jobs' && op === 'update') {
            jobUpdates.push({ id: String(filters['eq:id']), patch: payload as Record<string, unknown> });
            return { data: [], error: null };
          }
          if (table === 'background_jobs' && op === 'select' && opts?.head) {
            return { data: null, count: 0, error: null };
          }
          if (table === 'product_images' && op === 'update') {
            stampedTables.push(table);
            return { data: [], error: null };
          }
          if (table === 'audit_logs' && op === 'insert') {
            audits.push(payload as Record<string, unknown>);
            return { data: [], error: null };
          }
          return { data: [], error: null };
        }),
    } as unknown as AdminClientLike;

    const r = await handleMediaLegalEraseWorker(new Request('http://localhost/e', { method: 'POST' }), {
      authorize: async () => ({ authorized: true, mode: 'cron', actorId: null }),
      createAdminClient: () => client,
      workerId: 'w-1',
    });
    expect(r.status).toBe(200);
    expect(await r.json()).toEqual({ processed: 3, erased: 1, failed: 2, deadLettered: 1, workerId: 'w-1' });
    expect(rpc).toHaveBeenCalledWith('claim_background_jobs', expect.objectContaining({
      p_job_type: 'storage_legal_erase',
      p_worker_id: 'w-1',
    }));
    expect(stampedTables).toEqual(['product_images']);
    expect(jobUpdates.find((u) => u.id === 'job-oe-fail')?.patch).toMatchObject({ status: 'failed' });
    expect(jobUpdates.find((u) => u.id === 'job-oe-fail')?.patch.attempts).toBeUndefined(); // No double-increment!
    expect(jobUpdates.find((u) => u.id === 'job-bad')?.patch).toMatchObject({ status: 'dead_letter' });
    expect(audits.map((a) => a.action)).toEqual([
      'STORAGE_OBJECT_LEGALLY_ERASED',
      'STORAGE_LEGAL_ERASE_RETRY_SCHEDULED',
      'STORAGE_LEGAL_ERASE_DEAD_LETTER',
    ]);
  });
});

// =============================================================================
// 5. verification-expiry-alerts
// =============================================================================
describe('verification-expiry-alerts handler', () => {
  it('computes deterministic warning buckets and dedup keys', () => {
    const now = new Date('2026-12-22T00:00:00Z');
    expect(computeWarningBucket('2026-12-20', now)).toBe('expired');
    expect(computeWarningBucket('2026-12-28', now)).toBe('7d');
    expect(computeWarningBucket('2027-01-03', now)).toBe('14d');
    expect(computeWarningBucket('2027-01-18', now)).toBe('30d');
    expect(computeWarningBucket('2027-03-01', now)).toBeNull();
    expect(buildExpiryDedupKey('seller_document', 'd-1', '2026-12-28', '7d')).toBe('seller_document:d-1:2026-12-28:7d');
  });

  it('deduplicates concurrent/repeated runs via background_jobs unique dedup_key', async () => {
    const seenKeys = new Set<string>();
    const insertedNotifs: unknown[] = [];

    const client = {
      rpc: vi.fn(),
      storage: { from: vi.fn() },
      from: (table: string) =>
        makeBuilder((op, payload) => {
          if (table === 'seller_documents') {
            return {
              data: [
                {
                  id: 'doc-1',
                  document_type: 'fssai_license',
                  expires_at: '2026-12-28',
                  sellers: { user_id: 'u-sel', business_name: 'Fresh Farm' },
                },
              ],
              error: null,
            };
          }
          if (table === 'lab_reports' || table === 'awarded_verification_badges') {
            return { data: [], error: null };
          }
          if (table === 'background_jobs' && op === 'insert') {
            const dk = String((payload as Record<string, unknown>).dedup_key);
            if (seenKeys.has(dk)) {
              return { data: null, error: { code: '23505', message: 'duplicate key value violates unique constraint' } };
            }
            seenKeys.add(dk);
            return { data: { id: `job-${seenKeys.size}` }, error: null };
          }
          if (table === 'background_jobs' && op === 'update') {
            return { data: [], error: null };
          }
          if (table === 'notifications' && op === 'insert') {
            insertedNotifs.push(payload);
            return { data: [], error: null };
          }
          return { data: [], error: null };
        }),
    } as unknown as AdminClientLike;

    const invoke = () =>
      handleVerificationExpiryAlerts(new Request('http://localhost/v', { method: 'POST' }), {
        authorize: async () => ({ authorized: true, mode: 'cron', actorId: null }),
        createAdminClient: () => client,
        now: () => new Date('2026-12-22T00:00:00Z'),
      });

    const [r1, r2] = await Promise.all([invoke(), invoke()]);
    const b1 = await r1.json();
    const b2 = await r2.json();
    expect(b1.created + b2.created).toBe(1);
    expect(b1.skippedDuplicates + b2.skippedDuplicates).toBe(1);
    expect(insertedNotifs).toHaveLength(1);
  });
});

// =============================================================================
// 6. media-validate-upload 3 MB alignment
// =============================================================================
describe('media-validate-upload bucket limit alignment', () => {
  it('enforces 3 MB (3 * 1024 * 1024) for product-media-staging matching migration 00021', () => {
    const src = readFileSync(
      resolve(__dirname, '../media-validate-upload/index.ts'),
      'utf8',
    );
    expect(src).toContain("'product-media-staging': 3 * 1024 * 1024");
    expect(src).not.toContain("'product-media-staging': 5 * 1024 * 1024");
  });
});

// =============================================================================
// 7. notifications-dispatch + adapters
// =============================================================================
describe('notifications-dispatch & adapters', () => {
  it('masks PII and stays disabled by default even when credentials exist without NOTIFICATIONS_LIVE_ENABLED', async () => {
    expect(maskRecipient('email', 'alice@example.com')).toBe('a***@example.com');
    expect(maskRecipient('sms', '+919876543210')).toBe('***3210');

    const adapter = resolveNotificationAdapter(
      'email',
      makeEnv({
        EMAIL_PROVIDER: 'generic_webhook',
        EMAIL_PROVIDER_API_KEY: 'dummy_key',
        EMAIL_PROVIDER_WEBHOOK_URL: 'https://example.invalid/send',
      }),
    );
    const res = await adapter.send({
      channel: 'email',
      to: 'alice@example.com',
      message: 'Hello',
      idempotencyKey: 'k-1',
    });
    expect(res.status).toBe('disabled');
    expect(res.retryable).toBe(false);
  });

  it('sends when explicitly enabled, deduplicates repeats, retries 503, and dead-letters 400', async () => {
    const seen = new Set<string>();
    const updates: Array<Record<string, unknown>> = [];
    const audits: Array<Record<string, unknown>> = [];

    const client = {
      rpc: vi.fn(),
      storage: { from: vi.fn() },
      from: (table: string) =>
        makeBuilder((op, payload) => {
          if (table === 'background_jobs' && op === 'insert') {
            const dk = String((payload as Record<string, unknown>).dedup_key);
            if (seen.has(dk)) return { data: null, error: { code: '23505', message: 'duplicate key' } };
            seen.add(dk);
            return { data: { id: `nj-${seen.size}` }, error: null };
          }
          if (table === 'background_jobs' && op === 'update') {
            updates.push(payload as Record<string, unknown>);
            return { data: [], error: null };
          }
          if (table === 'audit_logs' && op === 'insert') {
            audits.push(payload as Record<string, unknown>);
            return { data: [], error: null };
          }
          return { data: [], error: null };
        }),
    } as unknown as AdminClientLike;

    const liveEnv = makeEnv({
      NOTIFICATIONS_LIVE_ENABLED: 'true',
      EMAIL_PROVIDER: 'smtp_gateway',
      EMAIL_PROVIDER_API_KEY: 'test_only_not_real',
      EMAIL_PROVIDER_WEBHOOK_URL: 'https://notify.test.invalid/email',
    });

    const mockFetch = vi
      .fn()
      .mockResolvedValueOnce(new Response(JSON.stringify({ id: 'ext-1' }), { status: 200 }))
      .mockResolvedValueOnce(new Response('busy', { status: 503 }))
      .mockResolvedValueOnce(new Response('bad', { status: 400 }));

    const sendReq = (idempotencyKey: string) =>
      handleNotificationsDispatch(
        new Request('http://localhost/n', {
          method: 'POST',
          body: JSON.stringify({ channel: 'email', to: 'alice@example.com', message: 'Hi', idempotencyKey }),
        }),
        {
          authorize: async () => ({ authorized: true, mode: 'cron', actorId: null }),
          createAdminClient: () => client,
          getEnv: liveEnv,
          fetchImpl: mockFetch,
        },
      );

    const r1 = await sendReq('idem-1');
    expect(r1.status).toBe(200);
    expect(await r1.json()).toMatchObject({ dispatched: true, externalId: 'ext-1', provider: 'smtp_gateway' });

    const rDup = await sendReq('idem-1');
    expect(rDup.status).toBe(200);
    expect(await rDup.json()).toMatchObject({ dispatched: false, idempotent: true });

    const r502 = await sendReq('idem-2');
    expect(r502.status).toBe(502);
    expect(updates.at(-1)).toMatchObject({ status: 'failed' });

    const r422 = await sendReq('idem-3');
    expect(r422.status).toBe(422);
    expect(updates.at(-1)).toMatchObject({ status: 'dead_letter' });

    // Confirm raw email never leaked to audit_logs
    expect(JSON.stringify(audits)).not.toContain('alice@example.com');
    expect(JSON.stringify(audits)).toContain('a***@example.com');
  });
});

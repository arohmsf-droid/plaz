// =============================================================================
// Core handler: payments-webhook (Batch F2 Hardened)
// - Verifies raw-body HMAC-SHA256 webhook signature using RazorpayAdapter.
// - Records received events into `payment_webhook_events` BEFORE processing
//   (when `adminClient.from` is available).
// - Handles `payment.captured` (atomic F1 RPC + late-capture routing),
//   `payment.failed` (never overwrites captured; releases active-attempt lock),
//   and safely ignores deferred `refund.*` events.
// =============================================================================
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';
import { computeHmacSha256Hex, constantTimeEqual } from '../_shared/payment-gateway.ts';
import { RazorpayAdapter } from '../_shared/razorpay-adapter.ts';

export async function verifyHmacSha256(
  rawBody: string,
  signature: string,
  secret: string,
): Promise<boolean> {
  if (!signature || !secret) return false;
  const computed = await computeHmacSha256Hex(rawBody, secret);
  return constantTimeEqual(computed, signature);
}

export interface PaymentsWebhookDeps {
  getEnv: EnvReader;
  createAdminClient: () => AdminClientLike;
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

type InboxClient = {
  from?: (table: string) => {
    insert?: (row: Record<string, unknown>) => Promise<{ error: { code?: string; message: string } | null }>;
    select?: (cols: string) => {
      eq: (c1: string, v1: unknown) => {
        eq: (c2: string, v2: unknown) => {
          eq: (c3: string, v3: unknown) => {
            maybeSingle: () => Promise<{ data: { processing_status?: string } | null; error: unknown }>;
          };
        };
      };
    };
    update?: (row: Record<string, unknown>) => {
      eq: (col: string, val: unknown) => {
        eq?: (col2: string, val2: unknown) => {
          in?: (col3: string, vals: unknown[]) => Promise<{ error: { message: string } | null }>;
        };
      };
    };
  };
};

export async function handlePaymentsWebhook(
  req: Request,
  deps: PaymentsWebhookDeps,
): Promise<Response> {
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405 });
  }

  const webhookSecret =
    deps.getEnv('RAZORPAY_WEBHOOK_SECRET') ??
    deps.getEnv('PAYMENT_GATEWAY_WEBHOOK_SECRET');
  if (!webhookSecret) {
    return json({ error: 'Webhook secret not configured' }, 500);
  }

  const rawBody = await req.text();
  const signature =
    req.headers.get('x-razorpay-signature') ??
    req.headers.get('x-webhook-signature') ??
    '';

  const adapter = new RazorpayAdapter({ webhookSecret });
  const valid = await adapter.verifyWebhookSignature(rawBody, signature);
  if (!valid) {
    return json({ error: 'Invalid webhook signature' }, 401);
  }

  let normalized;
  try {
    normalized = adapter.normalizeWebhookEvent(rawBody, {
      'x-razorpay-event-id': req.headers.get('x-razorpay-event-id'),
    });
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  const gatewayName = deps.getEnv('PAYMENT_GATEWAY_NAME') ?? normalized.provider;
  const gatewayAccountId = deps.getEnv('RAZORPAY_ACCOUNT_ID') ?? 'default';
  const adminClient = deps.createAdminClient();
  const inbox = adminClient as unknown as InboxClient;

  // Record received event BEFORE financial processing (unique per provider+account+event)
  if (typeof inbox.from === 'function') {
    const tbl = inbox.from('payment_webhook_events');
    if (tbl && typeof tbl.insert === 'function') {
      const { error: insErr } = await tbl.insert({
        gateway_name: gatewayName,
        gateway_account_id: gatewayAccountId,
        gateway_event_id: normalized.eventId,
        event_type: normalized.eventType,
        signature_valid: true,
        payment_reference: normalized.gatewayPaymentId,
        payload_sanitized: normalized.sanitizedPayload,
        processing_status: 'received',
      });
      if (insErr) {
        if (insErr.code === '23505' || /duplicate key|unique constraint/i.test(insErr.message)) {
          // Check prior processing_status so stuck 'received' or 'failed' events can safely retry
          if (typeof tbl.select === 'function') {
            const { data: existing } = await tbl
              .select('processing_status')
              .eq('gateway_name', gatewayName)
              .eq('gateway_account_id', gatewayAccountId)
              .eq('gateway_event_id', normalized.eventId)
              .maybeSingle();
            const st = existing?.processing_status;
            if (st === 'received' || st === 'failed') {
              // Fall through to idempotent retry processing
            } else {
              return json({ duplicate: true, acknowledged: true, eventId: normalized.eventId }, 200);
            }
          } else {
            return json({ duplicate: true, acknowledged: true, eventId: normalized.eventId }, 200);
          }
        } else {
          return json({ error: 'Failed to persist webhook event' }, 500);
        }
      }
    }
  }

  async function markInboxStatus(
    status: 'processed' | 'ignored' | 'failed',
    errorMessage?: string,
  ): Promise<{ ok: boolean; error?: string }> {
    if (typeof inbox.from !== 'function') return { ok: true };
    const tbl = inbox.from('payment_webhook_events');
    if (!tbl || typeof tbl.update !== 'function') return { ok: true };
    const q = tbl.update({
      processing_status: status,
      error_message: errorMessage ?? null,
      processed_at: status === 'failed' ? null : new Date().toISOString(),
    });
    let r = q.eq('gateway_event_id', normalized.eventId);
    if (r && typeof (r as { eq?: unknown }).eq === 'function') {
      r = (r as { eq: (c: string, v: unknown) => typeof r })
        .eq('gateway_name', gatewayName)
        .eq('gateway_account_id', gatewayAccountId);
    }
    let res: { error?: { message: string } | null } | undefined;
    if (status === 'failed' && r && typeof (r as { in?: unknown }).in === 'function') {
      res = (await (r as { in: (c: string, v: unknown[]) => Promise<unknown> }).in('processing_status', [
        'received',
        'processing',
        'failed',
      ])) as { error?: { message: string } | null } | undefined;
    } else if (r && typeof (r as Promise<unknown>).then === 'function') {
      res = (await (r as unknown as Promise<unknown>)) as
        | { error?: { message: string } | null }
        | undefined;
    } else {
      return { ok: false, error: 'Webhook inbox update returned unexpected result' };
    }
    if (res?.error) {
      return { ok: false, error: res.error.message };
    }
    return { ok: true };
  }

  // Handle payment.failed safely: update ONLY active ('initiated'/'authorized') attempts,
  // never overwrite captured/refunded payments, and never post financial ledger entries.
  if (normalized.eventType === 'payment.failed') {
    if (normalized.gatewayOrderId && typeof inbox.from === 'function') {
      const payTbl = inbox.from('payments');
      if (payTbl && typeof payTbl.update === 'function') {
        const q = payTbl
          .update({
            status: 'failed',
            failed_at: new Date().toISOString(),
            gateway_payment_id: normalized.gatewayPaymentId,
          })
          .eq('gateway_name', gatewayName);
        let updRes: { error?: { message: string } | null } | undefined;
        let ranUpdate = false;
        if (q.eq) {
          const q2 = q.eq('gateway_order_id', normalized.gatewayOrderId);
          if (q2.in) {
            ranUpdate = true;
            updRes = (await q2.in('status', ['initiated', 'authorized'])) as
              | { error?: { message: string } | null }
              | undefined;
          }
        }
        if (!ranUpdate || !updRes) {
          await markInboxStatus('failed', 'Payment failure update did not execute safely');
          return json({ error: 'Payment failure update returned unexpected result' }, 500);
        }
        if (updRes.error) {
          await markInboxStatus('failed', updRes.error.message);
          return json({ error: `Failed to record payment failure: ${updRes.error.message}` }, 500);
        }
      }
    }
    const inboxRes = await markInboxStatus('processed');
    if (!inboxRes.ok) {
      return json({ error: `Failed to finalize webhook inbox: ${inboxRes.error ?? 'unknown'}` }, 500);
    }
    return json(
      {
        acknowledged: true,
        event: 'payment.failed',
        gatewayOrderId: normalized.gatewayOrderId,
        gatewayPaymentId: normalized.gatewayPaymentId,
      },
      200,
    );
  }

  // Defer refund.* events in F2 (no live refund execution)
  if (normalized.eventType !== 'payment.captured') {
    const inboxRes = await markInboxStatus('ignored');
    if (!inboxRes.ok) {
      return json({ error: `Failed to finalize webhook inbox: ${inboxRes.error ?? 'unknown'}` }, 500);
    }
    return json({ ignored: true, event: normalized.eventType ?? null }, 200);
  }

  if (!normalized.gatewayOrderId || !normalized.gatewayPaymentId) {
    await markInboxStatus('failed', 'Missing payment order_id or id');
    return json({ error: 'Malformed webhook payload: missing payment order_id or id' }, 400);
  }
  if (
    typeof normalized.amountPaise !== 'number' ||
    !Number.isInteger(normalized.amountPaise) ||
    normalized.amountPaise <= 0
  ) {
    await markInboxStatus('failed', 'Amount must be positive integer in paise');
    return json({ error: 'Malformed webhook payload: amount must be a positive integer in paise' }, 400);
  }

  const { data, error } = await adminClient.rpc('process_payment_capture', {
    p_gateway_name: gatewayName,
    p_gateway_order_id: normalized.gatewayOrderId,
    p_gateway_payment_id: normalized.gatewayPaymentId,
    p_amount_paise: normalized.amountPaise,
    p_currency: normalized.currency,
    p_gateway_status: normalized.status || 'captured',
    p_gateway_response: normalized.sanitizedPayload,
    p_payment_method: normalized.method,
    p_actor_user_id: null,
  });

  if (error) {
    await markInboxStatus('failed', error.message);
    const isConflict = /amount mismatch|currency mismatch|different gateway_payment_id/i.test(error.message);
    return json({ error: error.message }, isConflict ? 409 : 500);
  }

  const res = (data ?? {}) as {
    ok?: boolean;
    found?: boolean;
    idempotent?: boolean;
    payment_id?: string;
    order_id?: string;
    journal_id?: string;
    late_capture?: boolean;
    exception_oversold?: boolean;
    reason?: string;
  };

  if (res.ok === false) {
    await markInboxStatus('failed', res.reason ?? 'payment_not_captured');
    if (res.found === false || res.reason === 'payment_not_found') {
      return json({ error: 'Matching payment not found', reason: res.reason }, 404);
    }
    return json({ error: 'Payment not captured', reason: res.reason ?? 'unknown' }, 422);
  }

  const capInboxRes = await markInboxStatus('processed');
  if (!capInboxRes.ok) {
    return json({ error: `Failed to finalize webhook inbox: ${capInboxRes.error ?? 'unknown'}` }, 500);
  }

  if (res.idempotent) {
    return json(
      {
        idempotent: true,
        paymentId: res.payment_id,
        orderId: res.order_id,
      },
      200,
    );
  }

  return json(
    {
      captured: true,
      paymentId: res.payment_id,
      orderId: res.order_id,
      journalId: res.journal_id,
      lateCapture: Boolean(res.late_capture),
      exceptionOversold: Boolean(res.exception_oversold),
    },
    200,
  );
}

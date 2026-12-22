// =============================================================================
// Core handler: payments-webhook
// Verifies HMAC-SHA256 webhook signature and delegates payment capture,
// reservation confirmation, order confirmation, and balanced double-entry
// ledger posting atomically to `public.process_payment_capture()`.
// Zero direct writes to `payments`, `orders`, or `financial_ledger_entries`.
// =============================================================================
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';

export async function verifyHmacSha256(
  rawBody: string,
  signature: string,
  secret: string,
): Promise<boolean> {
  if (!signature || !secret) return false;
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    'raw',
    enc.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const digest = await crypto.subtle.sign('HMAC', key, enc.encode(rawBody));
  const computed = Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');

  if (computed.length !== signature.length) return false;
  let mismatch = 0;
  for (let i = 0; i < computed.length; i++) {
    mismatch |= computed.charCodeAt(i) ^ signature.charCodeAt(i);
  }
  return mismatch === 0;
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

export async function handlePaymentsWebhook(
  req: Request,
  deps: PaymentsWebhookDeps,
): Promise<Response> {
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405 });
  }

  const webhookSecret = deps.getEnv('PAYMENT_GATEWAY_WEBHOOK_SECRET');
  if (!webhookSecret) {
    return json({ error: 'Webhook secret not configured' }, 500);
  }

  const rawBody = await req.text();
  const signature =
    req.headers.get('x-razorpay-signature') ??
    req.headers.get('x-webhook-signature') ??
    '';

  const valid = await verifyHmacSha256(rawBody, signature, webhookSecret);
  if (!valid) {
    return json({ error: 'Invalid webhook signature' }, 401);
  }

  let payload: {
    event?: string;
    payload?: {
      payment?: {
        entity?: {
          id?: string;
          order_id?: string;
          amount?: number;
          currency?: string;
          method?: string;
          status?: string;
        };
      };
    };
  };
  try {
    payload = JSON.parse(rawBody);
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  if (payload.event !== 'payment.captured') {
    return json({ ignored: true, event: payload.event ?? null }, 200);
  }

  const entity = payload.payload?.payment?.entity;
  if (!entity?.order_id || !entity?.id) {
    return json({ error: 'Malformed webhook payload: missing payment order_id or id' }, 400);
  }
  if (typeof entity.amount !== 'number' || !Number.isInteger(entity.amount) || entity.amount <= 0) {
    return json({ error: 'Malformed webhook payload: amount must be a positive integer in paise' }, 400);
  }

  const gatewayName = deps.getEnv('PAYMENT_GATEWAY_NAME') ?? 'razorpay';
  const currency = (entity.currency ?? 'INR').toUpperCase();
  const gatewayStatus = entity.status ?? 'captured';

  const adminClient = deps.createAdminClient();
  const { data, error } = await adminClient.rpc('process_payment_capture', {
    p_gateway_name: gatewayName,
    p_gateway_order_id: entity.order_id,
    p_gateway_payment_id: entity.id,
    p_amount_paise: entity.amount,
    p_currency: currency,
    p_gateway_status: gatewayStatus,
    p_gateway_response: entity,
    p_payment_method: entity.method ?? null,
    p_actor_user_id: null,
  });

  if (error) {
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
    exception_oversold?: boolean;
    reason?: string;
  };

  if (res.ok === false) {
    if (res.found === false || res.reason === 'payment_not_found') {
      return json({ error: 'Matching payment not found', reason: res.reason }, 404);
    }
    return json({ error: 'Payment not captured', reason: res.reason ?? 'unknown' }, 422);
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
      exceptionOversold: Boolean(res.exception_oversold),
    },
    200,
  );
}

// =============================================================================
// Supabase Edge Function: payments-webhook
// Verifies HMAC-SHA256 signature from regulated payment gateway, marks payment
// captured idempotently, appends immutable financial_ledger_entries, and
// transitions order to `confirmed`.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

async function verifyHmacSha256(
  rawBody: string,
  signature: string,
  secret: string,
): Promise<boolean> {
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

Deno.serve(async (req) => {
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405 });
  }

  const webhookSecret = Deno.env.get('PAYMENT_GATEWAY_WEBHOOK_SECRET');
  if (!webhookSecret) {
    return new Response(JSON.stringify({ error: 'Webhook secret not configured' }), {
      status: 500,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const rawBody = await req.text();
  const signature = req.headers.get('x-razorpay-signature') ?? req.headers.get('x-webhook-signature') ?? '';

  const valid = await verifyHmacSha256(rawBody, signature, webhookSecret);
  if (!valid) {
    return new Response(JSON.stringify({ error: 'Invalid webhook signature' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const payload = JSON.parse(rawBody) as {
    event?: string;
    payload?: {
      payment?: {
        entity?: {
          id: string;
          order_id: string;
          amount: number;
          method?: string;
          status?: string;
        };
      };
    };
  };

  if (payload.event !== 'payment.captured') {
    return new Response(JSON.stringify({ ignored: true, event: payload.event }), {
      status: 200,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const entity = payload.payload?.payment?.entity;
  if (!entity?.order_id || !entity?.id) {
    return new Response(JSON.stringify({ error: 'Malformed webhook payload' }), {
      status: 400,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const { data: payment } = await adminClient
    .from('payments')
    .select('id, order_id, amount_inr, status')
    .eq('gateway_order_id', entity.order_id)
    .single();

  if (!payment) {
    return new Response(JSON.stringify({ error: 'Matching payment not found' }), { status: 404 });
  }

  if (payment.status === 'captured') {
    return new Response(JSON.stringify({ idempotent: true }), { status: 200 });
  }

  await adminClient
    .from('payments')
    .update({
      gateway_payment_id: entity.id,
      payment_method: entity.method ?? null,
      status: 'captured',
      captured_at: new Date().toISOString(),
      gateway_response_json: entity,
    })
    .eq('id', payment.id);

  await adminClient
    .from('orders')
    .update({ status: 'confirmed', placed_at: new Date().toISOString() })
    .eq('id', payment.order_id)
    .eq('status', 'pending_payment');

  await adminClient.from('financial_ledger_entries').insert({
    entry_type: 'payment_capture',
    direction: 'credit',
    account_scope: 'platform',
    order_id: payment.order_id,
    payment_id: payment.id,
    amount_inr: payment.amount_inr,
    description: `Gateway payment captured (${entity.id})`,
    metadata_json: { gateway_order_id: entity.order_id },
  });

  return new Response(JSON.stringify({ captured: true, paymentId: payment.id }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
});

// =============================================================================
// Core handler: payments-verify-callback (Batch F2)
// Verifies Razorpay browser callback HMAC-SHA256 signature on the server.
// NEVER trusts browser callback data alone as proof of payment capture:
// - Without configured provider API credentials, returns 202 pending_webhook_confirmation.
// - With configured provider API credentials, fetches authoritative payment status
//   from the adapter, validates order/amount/currency, and delegates to F1 RPC.
// =============================================================================
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';
import type { PaymentGatewayAdapter } from '../_shared/payment-gateway.ts';
import { RazorpayAdapter } from '../_shared/razorpay-adapter.ts';

export interface VerifyCallbackDeps {
  getEnv: EnvReader;
  createAdminClient: () => AdminClientLike;
  authenticateUser: (authHeader: string) => Promise<{ id: string } | null>;
  createAdapter?: (config: { keyId: string; keySecret: string }) => PaymentGatewayAdapter;
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      'Access-Control-Allow-Origin': '*',
      'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
      'Access-Control-Allow-Methods': 'POST, OPTIONS',
      'Content-Type': 'application/json',
    },
  });
}

export async function handleVerifyPaymentCallback(
  req: Request,
  deps: VerifyCallbackDeps,
): Promise<Response> {
  if (req.method === 'OPTIONS') return json({ ok: true }, 200);
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return json({ error: 'Unauthorized' }, 401);

  const user = await deps.authenticateUser(authHeader);
  if (!user) return json({ error: 'Unauthorized' }, 401);

  let body: {
    orderId?: string;
    gatewayOrderId?: string;
    gatewayPaymentId?: string;
    signature?: string;
  };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  const orderId = body.orderId?.trim();
  const gatewayOrderId = body.gatewayOrderId?.trim();
  const gatewayPaymentId = body.gatewayPaymentId?.trim();
  const signature = body.signature?.trim();
  if (!orderId || !gatewayOrderId || !gatewayPaymentId || !signature) {
    return json(
      { error: 'orderId, gatewayOrderId, gatewayPaymentId, and signature are required' },
      400,
    );
  }

  const adminClient = deps.createAdminClient();
  const { data: order, error: ordErr } = await adminClient
    .from('orders')
    .select('id, status, customers!inner(user_id)')
    .eq('id', orderId)
    .single();
  if (ordErr || !order) return json({ error: 'Order not found' }, 404);

  const join = order.customers as unknown as { user_id?: string } | { user_id?: string }[] | null;
  const owner = Array.isArray(join) ? join[0]?.user_id : join?.user_id;
  if (!owner || owner !== user.id) return json({ error: 'Forbidden' }, 403);

  const { data: pay, error: payErr } = await adminClient
    .from('payments')
    .select('id, order_id, revision_id, gateway_name, gateway_order_id, amount_inr, currency, status')
    .eq('order_id', orderId)
    .eq('gateway_order_id', gatewayOrderId)
    .single();
  if (payErr || !pay) {
    return json({ error: 'Payment attempt not found for this order and gatewayOrderId' }, 404);
  }

  const keyId = deps.getEnv('RAZORPAY_KEY_ID') ?? deps.getEnv('PAYMENT_GATEWAY_KEY_ID') ?? '';
  const keySecret = deps.getEnv('RAZORPAY_KEY_SECRET') ?? deps.getEnv('PAYMENT_GATEWAY_KEY_SECRET') ?? '';
  const adapter = deps.createAdapter
    ? deps.createAdapter({ keyId, keySecret })
    : new RazorpayAdapter({ keyId, keySecret });

  if (!adapter.configured) {
    return json(
      {
        verified: false,
        status: 'pending_webhook_confirmation',
        paymentId: pay.id,
        reason: 'gateway_credentials_not_configured',
      },
      202,
    );
  }

  const sigValid = await adapter.verifyPaymentSignature({
    gatewayOrderId,
    gatewayPaymentId,
    signature,
  });
  if (!sigValid) {
    return json({ error: 'Invalid payment callback signature' }, 401);
  }

  // Reconcile authoritatively with provider status — never trust browser success alone
  const providerStatus = await adapter.fetchPaymentStatus(gatewayPaymentId);
  const expectedPaise = Math.round(Number(pay.amount_inr) * 100);
  if (
    providerStatus.gatewayPaymentId !== gatewayPaymentId ||
    providerStatus.gatewayOrderId !== gatewayOrderId ||
    providerStatus.currency !== 'INR' ||
    providerStatus.amountPaise !== expectedPaise
  ) {
    return json(
      {
        error: 'Authoritative gateway payment data does not match PLAZ payment record',
        status: 'mismatch',
      },
      409,
    );
  }

  if (providerStatus.state !== 'captured') {
    return json(
      {
        verified: true,
        status: 'pending_webhook_confirmation',
        providerState: providerStatus.state,
        paymentId: pay.id,
      },
      202,
    );
  }

  const { data: capData, error: capErr } = await adminClient.rpc('process_payment_capture', {
    p_gateway_name: String(pay.gateway_name),
    p_gateway_order_id: gatewayOrderId,
    p_gateway_payment_id: gatewayPaymentId,
    p_amount_paise: providerStatus.amountPaise,
    p_currency: providerStatus.currency,
    p_gateway_status: 'captured',
    p_gateway_response: { source: 'callback_reconciled' },
    p_payment_method: providerStatus.method,
    p_actor_user_id: user.id,
  });
  if (capErr) return json({ error: capErr.message }, 409);
  if (capData && typeof capData === 'object' && (capData as { ok?: boolean }).ok === false) {
    return json(
      { error: (capData as { error?: string }).error ?? 'Payment capture rejected by server.' },
      409,
    );
  }

  return json(
    {
      verified: true,
      status: 'captured',
      capture: capData ?? null,
    },
    200,
  );
}

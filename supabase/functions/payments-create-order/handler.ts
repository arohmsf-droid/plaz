// =============================================================================
// Core handler: payments-create-order (Batch F2 / F12.14.2 Hardened)
// Uses F1 `initiate_payment_attempt()` RPC (ZERO direct inserts into payments)
// and provider-independent `PaymentGatewayAdapter` (Razorpay sandbox-ready).
// Credentials remain absent by default; wallet remains disabled (403).
// =============================================================================
import { corsHeaders, handleCorsOptions } from '../_shared/cors.ts';
import { RazorpayAdapter } from '../_shared/razorpay-adapter.ts';
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';
import type { PaymentGatewayAdapter } from '../_shared/payment-gateway.ts';

export interface PaymentsCreateOrderDeps {
  getEnv: EnvReader;
  createAdminClient: () => AdminClientLike;
  authenticateUser: (authHeader: string) => Promise<{ id: string } | null>;
  createAdapter?: (cfg: {
    keyId: string;
    keySecret: string;
    webhookSecret: string;
  }) => PaymentGatewayAdapter;
}

function readFirstNonEmptyEnv(getEnv: EnvReader, ...names: string[]): string {
  for (const name of names) {
    const val = getEnv(name)?.trim();
    if (val) return val;
  }
  return '';
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

type DbClient = AdminClientLike & {
  from: (table: string) => {
    select: (cols: string) => {
      eq: (col: string, val: unknown) => {
        single: () => Promise<{ data: Record<string, unknown> | null; error: { message: string } | null }>;
        maybeSingle: () => Promise<{ data: Record<string, unknown> | null; error: { message: string } | null }>;
      };
    };
    update: (row: Record<string, unknown>) => {
      eq: (col: string, val: unknown) => Promise<{ error: { message: string } | null }>;
    };
  };
};

export async function handlePaymentsCreateOrder(
  req: Request,
  deps: PaymentsCreateOrderDeps,
): Promise<Response> {
  const preflight = handleCorsOptions(req);
  if (preflight) return preflight;
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return json({ error: 'Missing Authorization header' }, 401);
    }

    const user = await deps.authenticateUser(authHeader);
    if (!user) {
      return json({ error: 'Unauthorized' }, 401);
    }

    const keyId = readFirstNonEmptyEnv(deps.getEnv, 'RAZORPAY_KEY_ID', 'PAYMENT_GATEWAY_KEY_ID');
    const keySecret = readFirstNonEmptyEnv(deps.getEnv, 'RAZORPAY_KEY_SECRET', 'PAYMENT_GATEWAY_KEY_SECRET');
    const webhookSecret = readFirstNonEmptyEnv(
      deps.getEnv,
      'RAZORPAY_WEBHOOK_SECRET',
      'PAYMENT_GATEWAY_WEBHOOK_SECRET',
    );

    let body: {
      orderId?: string;
      idempotencyKey?: string;
      paymentMethod?: string;
    };
    try {
      body = (await req.json()) as {
        orderId?: string;
        idempotencyKey?: string;
        paymentMethod?: string;
      };
    } catch {
      return json({ error: 'Malformed JSON payload' }, 400);
    }

    if (!body.orderId) {
      return json({ error: 'orderId is required' }, 400);
    }

    const idemKey = typeof body.idempotencyKey === 'string' ? body.idempotencyKey.trim() : '';
    if (!idemKey || idemKey.length < 8 || idemKey.length > 128 || !/^[a-zA-Z0-9._:-]+$/.test(idemKey)) {
      return json(
        {
          error: 'A valid idempotencyKey (8-128 chars: letters, digits, ., _, :, -) is required',
        },
        400,
      );
    }

    if (body.paymentMethod === 'wallet') {
      return json(
        {
          error: 'Stored-value customer wallet is disabled pending regulatory compliance review.',
        },
        403,
      );
    }

    const adminClient = deps.createAdminClient() as DbClient;
    const { data: order, error: orderErr } = await adminClient
      .from('orders')
      .select('id, order_number, customer_id, status, customers!inner(user_id)')
      .eq('id', body.orderId)
      .single();

    if (orderErr || !order) {
      return json({ error: 'Order not found' }, 404);
    }

    const customersJoin = order.customers as unknown as
      | { user_id?: string }
      | { user_id?: string }[]
      | null;
    const customerOwner = Array.isArray(customersJoin) ? customersJoin[0]?.user_id : customersJoin?.user_id;
    if (!customerOwner || customerOwner !== user.id) {
      return json({ error: 'Forbidden' }, 403);
    }

    const adapter = deps.createAdapter
      ? deps.createAdapter({ keyId, keySecret, webhookSecret })
      : new RazorpayAdapter({ keyId, keySecret, webhookSecret });

    // F1 authoritative attempt creation (never accepts client amount; enforces revision & lock)
    const { data: attemptData, error: attemptErr } = await adminClient.rpc('initiate_payment_attempt', {
      p_order_id: order.id,
      p_idempotency_key: idemKey,
      p_payment_method: body.paymentMethod ?? 'upi',
      p_gateway_name: adapter.configured ? adapter.providerName : 'sandbox_unconfigured',
      p_ttl_minutes: 30,
    });

    if (attemptErr || !attemptData) {
      return json({ error: attemptErr?.message ?? 'Unable to initiate payment attempt.' }, 409);
    }

    const attempt = attemptData as {
      payment_id: string;
      order_id: string;
      revision_id: string | null;
      amount_inr: number;
      status: string;
      idempotent: boolean;
      gateway_order_id?: string | null;
    };

    let gatewayOrderId: string | null = attempt.gateway_order_id ?? null;

    if (adapter.configured) {
      if (!attempt.idempotent) {
        const gwOrder = await adapter.createGatewayOrder({
          amountInr: Number(attempt.amount_inr),
          currency: 'INR',
          receipt: String(order.order_number ?? attempt.payment_id).slice(0, 40),
          notes: {
            plaz_order_id: attempt.order_id,
            plaz_payment_id: attempt.payment_id,
          },
        });
        gatewayOrderId = gwOrder.gatewayOrderId;
        const { error: gwUpdErr } = await adminClient
          .from('payments')
          .update({ gateway_order_id: gatewayOrderId })
          .eq('id', attempt.payment_id);
        if (gwUpdErr) {
          return json(
            {
              error: 'Gateway order created but failed to persist gateway_order_id',
              paymentId: attempt.payment_id,
            },
            500,
          );
        }
      } else {
        // Idempotent retry: retrieve persisted gateway_order_id; never create a duplicate gateway order.
        if (!gatewayOrderId) {
          const { data: existingPay, error: existingErr } = await adminClient
            .from('payments')
            .select('gateway_order_id')
            .eq('id', attempt.payment_id)
            .maybeSingle();
          if (existingErr) {
            return json(
              {
                error: 'Unable to retrieve existing payment gateway_order_id',
                paymentId: attempt.payment_id,
              },
              503,
            );
          }
          gatewayOrderId =
            typeof existingPay?.gateway_order_id === 'string' && existingPay.gateway_order_id.trim()
              ? existingPay.gateway_order_id.trim()
              : null;
        }

        // Adapter supports fetchGatewayOrder(id) only (no receipt/notes search endpoint).
        // Fail closed with 503 instead of returning HTTP 200 with gateway_order_id = null.
        if (!gatewayOrderId) {
          return json(
            {
              error:
                'Existing payment attempt has no persisted gateway_order_id; manual reconciliation required before retrying.',
              paymentId: attempt.payment_id,
              reconciliationRequired: true,
            },
            503,
          );
        }
      }
    }

    // Return ONLY public checkout details (never secrets or raw provider payloads)
    return json(
      {
        payment: {
          id: attempt.payment_id,
          order_id: attempt.order_id,
          revision_id: attempt.revision_id,
          amount_inr: Number(attempt.amount_inr),
          currency: 'INR',
          status: attempt.status,
          gateway_name: adapter.configured ? adapter.providerName : 'sandbox_unconfigured',
          gateway_order_id: gatewayOrderId,
          idempotent: attempt.idempotent,
        },
        gatewayConfigured: adapter.configured,
        publicKeyId: adapter.configured ? keyId : null,
      },
      200,
    );
  } catch (err) {
    return json({ error: (err as Error).message }, 500);
  }
}

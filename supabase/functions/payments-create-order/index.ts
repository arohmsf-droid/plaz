// =============================================================================
// Supabase Edge Function: payments-create-order (Batch F2)
// Uses F1 `initiate_payment_attempt()` RPC (ZERO direct inserts into payments)
// and provider-independent `PaymentGatewayAdapter` (Razorpay sandbox-ready).
// Credentials remain absent by default; wallet remains disabled (403).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { corsHeaders, handleCorsOptions } from '../_shared/cors.ts';
import { RazorpayAdapter } from '../_shared/razorpay-adapter.ts';

Deno.serve(async (req) => {
  const preflight = handleCorsOptions(req);
  if (preflight) return preflight;
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: corsHeaders });
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Missing Authorization header' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const keyId = Deno.env.get('RAZORPAY_KEY_ID') ?? Deno.env.get('PAYMENT_GATEWAY_KEY_ID') ?? '';
    const keySecret = Deno.env.get('RAZORPAY_KEY_SECRET') ?? Deno.env.get('PAYMENT_GATEWAY_KEY_SECRET') ?? '';
    const webhookSecret = Deno.env.get('RAZORPAY_WEBHOOK_SECRET') ?? Deno.env.get('PAYMENT_GATEWAY_WEBHOOK_SECRET') ?? '';

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const {
      data: { user },
      error: authError,
    } = await userClient.auth.getUser();
    if (authError || !user) {
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const body = (await req.json()) as {
      orderId?: string;
      idempotencyKey?: string;
      paymentMethod?: string;
    };
    if (!body.orderId) {
      return new Response(JSON.stringify({ error: 'orderId is required' }), {
        status: 400,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }
    if (body.paymentMethod === 'wallet') {
      return new Response(
        JSON.stringify({
          error: 'Stored-value customer wallet is disabled pending regulatory compliance review.',
        }),
        { status: 403, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      );
    }

    const adminClient = createClient(supabaseUrl, serviceKey);
    const { data: order, error: orderErr } = await adminClient
      .from('orders')
      .select('id, order_number, customer_id, status, customers!inner(user_id)')
      .eq('id', body.orderId)
      .single();

    if (orderErr || !order) {
      return new Response(JSON.stringify({ error: 'Order not found' }), {
        status: 404,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const customersJoin = order.customers as unknown as { user_id?: string } | { user_id?: string }[] | null;
    const customerOwner = Array.isArray(customersJoin) ? customersJoin[0]?.user_id : customersJoin?.user_id;
    if (!customerOwner || customerOwner !== user.id) {
      return new Response(JSON.stringify({ error: 'Forbidden' }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    const adapter = new RazorpayAdapter({ keyId, keySecret, webhookSecret });
    const idemKey = body.idempotencyKey?.trim() || `pay_${order.id}_${Date.now()}`;

    // F1 authoritative attempt creation (never accepts client amount; enforces revision & lock)
    const { data: attemptData, error: attemptErr } = await adminClient.rpc('initiate_payment_attempt', {
      p_order_id: order.id,
      p_idempotency_key: idemKey,
      p_payment_method: body.paymentMethod ?? 'upi',
      p_gateway_name: adapter.configured ? adapter.providerName : 'sandbox_unconfigured',
      p_ttl_minutes: 30,
    });

    if (attemptErr || !attemptData) {
      return new Response(
        JSON.stringify({ error: attemptErr?.message ?? 'Unable to initiate payment attempt.' }),
        { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      );
    }

    const attempt = attemptData as {
      payment_id: string;
      order_id: string;
      revision_id: string | null;
      amount_inr: number;
      status: string;
      idempotent: boolean;
    };

    let gatewayOrderId: string | null = null;
    if (adapter.configured && !attempt.idempotent) {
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
      await adminClient
        .from('payments')
        .update({ gateway_order_id: gatewayOrderId })
        .eq('id', attempt.payment_id);
    }

    // Return ONLY public checkout details (never secrets or raw provider payloads)
    return new Response(
      JSON.stringify({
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
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    return new Response(JSON.stringify({ error: (err as Error).message }), {
      status: 500,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }
});

// =============================================================================
// Supabase Edge Function: payments-create-order
// Creates a regulated payment gateway checkout order (NO stored-value wallet).
// Secrets (set via `supabase secrets set`):
//   SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY, PAYMENT_GATEWAY_KEY_ID,
//   PAYMENT_GATEWAY_KEY_SECRET, PAYMENT_GATEWAY_NAME (default: razorpay)
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { headers: corsHeaders });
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
    const gatewayName = Deno.env.get('PAYMENT_GATEWAY_NAME') ?? 'razorpay';
    const gatewayKeyId = Deno.env.get('PAYMENT_GATEWAY_KEY_ID');
    const gatewayKeySecret = Deno.env.get('PAYMENT_GATEWAY_KEY_SECRET');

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

    const body = (await req.json()) as { orderId?: string; paymentMethod?: string };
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
      .select('id, order_number, customer_id, grand_total_inr, status, customers!inner(user_id)')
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

    if (order.status !== 'pending_payment') {
      return new Response(JSON.stringify({ error: `Order is already in status ${order.status}` }), {
        status: 409,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    // Batch D2 gate: block payment unless all seller decisions completed & latest revision confirmed
    const { data: gateData, error: gateErr } = await adminClient.rpc('is_order_payment_allowed', {
      p_order_id: order.id,
    });
    const gate = gateData as { allowed?: boolean; reason?: string; payable_amount_inr?: number } | null;
    if (gateErr || !gate?.allowed) {
      return new Response(
        JSON.stringify({
          error: 'Payment blocked until fulfilment decisions and any required customer revision confirmation are complete.',
          reason: gate?.reason ?? gateErr?.message ?? 'payment_gate_blocked',
        }),
        { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
      );
    }
    const payableAmountInr = Number(gate.payable_amount_inr ?? order.grand_total_inr);

    let gatewayOrderId: string | null = null;
    if (gatewayName === 'razorpay' && gatewayKeyId && gatewayKeySecret) {
      const credentials = btoa(`${gatewayKeyId}:${gatewayKeySecret}`);
      const gwRes = await fetch('https://api.razorpay.com/v1/orders', {
        method: 'POST',
        headers: {
          Authorization: `Basic ${credentials}`,
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          amount: Math.round(payableAmountInr * 100),
          currency: 'INR',
          receipt: order.order_number,
        }),
      });
      if (!gwRes.ok) {
        const text = await gwRes.text();
        return new Response(JSON.stringify({ error: 'Payment gateway error', details: text }), {
          status: 502,
          headers: { ...corsHeaders, 'Content-Type': 'application/json' },
        });
      }
      const gwData = (await gwRes.json()) as { id: string };
      gatewayOrderId = gwData.id;
    }

    const { data: payment, error: payErr } = await adminClient
      .from('payments')
      .insert({
        order_id: order.id,
        customer_id: order.customer_id,
        gateway_name: gatewayName,
        gateway_order_id: gatewayOrderId,
        payment_method: body.paymentMethod ?? 'upi',
        amount_inr: payableAmountInr,
        status: 'initiated',
      })
      .select('id, gateway_name, gateway_order_id, amount_inr, currency, status')
      .single();

    if (payErr) {
      return new Response(JSON.stringify({ error: payErr.message }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }

    return new Response(
      JSON.stringify({
        payment,
        gatewayConfigured: Boolean(gatewayKeyId && gatewayKeySecret),
        gatewayKeyId: gatewayKeyId ?? null,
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

// =============================================================================
// Supabase Edge Function: payments-status (Batch F2)
// Authenticated customer endpoint returning ONLY safe PLAZ DB payment state.
// Never trusts browser callback status; never exposes secrets or raw payloads.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { getCorsHeaders, handleCorsOptions } from '../_shared/cors.ts';
import { createSlidingWindowRateLimiter } from '../_shared/rate-limit.ts';

const statusRateLimiter = createSlidingWindowRateLimiter(30, 60_000);

Deno.serve(async (req) => {
  const preflight = handleCorsOptions(req);
  if (preflight) return preflight;
  const headers = getCorsHeaders(req);
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers });
  }

  try {
    const authHeader = req.headers.get('Authorization');
    if (!authHeader) {
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }

    const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
    const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
    const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

    const userClient = createClient(supabaseUrl, anonKey, {
      global: { headers: { Authorization: authHeader } },
    });
    const {
      data: { user },
      error: authErr,
    } = await userClient.auth.getUser();
    if (authErr || !user) {
      return new Response(JSON.stringify({ error: 'Unauthorized' }), {
        status: 401,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }

    const rl = statusRateLimiter.check(user.id);
    if (!rl.allowed) {
      return new Response(JSON.stringify({ error: 'Too many status requests. Please retry shortly.' }), {
        status: 429,
        headers: { ...headers, 'Content-Type': 'application/json', 'Retry-After': String(rl.retryAfterSeconds) },
      });
    }

    let body: { orderId?: string };
    try {
      body = (await req.json()) as { orderId?: string };
    } catch {
      return new Response(JSON.stringify({ error: 'Invalid JSON request body' }), {
        status: 400,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }
    if (!body?.orderId || typeof body.orderId !== 'string') {
      return new Response(JSON.stringify({ error: 'orderId is required' }), {
        status: 400,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }

    const adminClient = createClient(supabaseUrl, serviceKey);
    const { data: order, error: ordErr } = await adminClient
      .from('orders')
      .select('id, status, customers!inner(user_id)')
      .eq('id', body.orderId)
      .single();
    if (ordErr || !order) {
      return new Response(JSON.stringify({ error: 'Order not found' }), {
        status: 404,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }

    const join = order.customers as unknown as { user_id?: string } | { user_id?: string }[] | null;
    const owner = Array.isArray(join) ? join[0]?.user_id : join?.user_id;
    if (!owner || owner !== user.id) {
      return new Response(JSON.stringify({ error: 'Forbidden' }), {
        status: 403,
        headers: { ...headers, 'Content-Type': 'application/json' },
      });
    }

    const { data: payment } = await adminClient
      .from('payments')
      .select('id, order_id, revision_id, gateway_name, gateway_order_id, amount_inr, currency, status, expires_at, captured_at, failed_at, created_at')
      .eq('order_id', body.orderId)
      .order('created_at', { ascending: false })
      .limit(1)
      .maybeSingle();

    return new Response(
      JSON.stringify({
        orderId: order.id,
        orderStatus: order.status,
        payment: payment ?? null,
      }),
      { status: 200, headers: { ...headers, 'Content-Type': 'application/json' } },
    );
  } catch (err) {
    return new Response(JSON.stringify({ error: (err as Error).message }), {
      status: 500,
      headers: { ...headers, 'Content-Type': 'application/json' },
    });
  }
});

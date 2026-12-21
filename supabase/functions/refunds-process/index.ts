// =============================================================================
// Supabase Edge Function: refunds-process
// Finance/Admin-only refund processor recording immutable ledger debit entries.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });
  }

  const adminClient = createClient(supabaseUrl, serviceKey);
  const { data: roles } = await adminClient
    .from('user_roles')
    .select('role')
    .eq('user_id', user.id);

  const authorized = (roles ?? []).some((r) =>
    ['super_admin', 'admin', 'finance_manager'].includes(r.role),
  );
  if (!authorized) {
    return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
  }

  const { refundId } = (await req.json()) as { refundId?: string };
  if (!refundId) {
    return new Response(JSON.stringify({ error: 'refundId required' }), { status: 400, headers: corsHeaders });
  }

  const { data: refund } = await adminClient
    .from('refunds')
    .select('id, payment_id, order_id, amount_inr, reason, status')
    .eq('id', refundId)
    .single();

  if (!refund) {
    return new Response(JSON.stringify({ error: 'Refund not found' }), { status: 404, headers: corsHeaders });
  }

  if (refund.status === 'completed') {
    return new Response(JSON.stringify({ idempotent: true }), { status: 200, headers: corsHeaders });
  }

  await adminClient
    .from('refunds')
    .update({ status: 'processing', approved_by: user.id })
    .eq('id', refund.id);

  // NOTE: Wire regulated payment gateway refund API here once credentials are configured.
  const gatewayConfigured = Boolean(Deno.env.get('PAYMENT_GATEWAY_KEY_SECRET'));
  if (!gatewayConfigured) {
    return new Response(
      JSON.stringify({
        status: 'processing',
        note: 'Payment gateway credentials not configured; refund queued for manual/API execution.',
      }),
      { status: 202, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }

  await adminClient.from('financial_ledger_entries').insert({
    entry_type: 'refund',
    direction: 'debit',
    account_scope: 'platform',
    order_id: refund.order_id,
    payment_id: refund.payment_id,
    amount_inr: refund.amount_inr,
    description: `Refund initiated: ${refund.reason}`,
  });

  return new Response(JSON.stringify({ refundId: refund.id, status: 'processing' }), {
    status: 200,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
});

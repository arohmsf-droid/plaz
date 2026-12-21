// =============================================================================
// Supabase Edge Function: settlements-generate
// Aggregates delivered order_items for a seller within [periodStart, periodEnd]
// into a draft seller_settlements statement for finance approval.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401 });

  const userClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_ANON_KEY') ?? '',
    { global: { headers: { Authorization: authHeader } } },
  );
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401 });

  const { data: roles } = await adminClient.from('user_roles').select('role').eq('user_id', user.id);
  const allowed = (roles ?? []).some((r) => ['super_admin', 'admin', 'finance_manager'].includes(r.role));
  if (!allowed) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403 });

  const { sellerId, periodStart, periodEnd } = (await req.json()) as {
    sellerId: string;
    periodStart: string;
    periodEnd: string;
  };

  const { data: items, error } = await adminClient
    .from('order_items')
    .select('line_subtotal_inr, commission_inr, seller_platform_fee_inr, seller_delivery_share_inr')
    .eq('seller_id', sellerId)
    .eq('fulfilment_status', 'delivered')
    .gte('updated_at', `${periodStart}T00:00:00Z`)
    .lte('updated_at', `${periodEnd}T23:59:59Z`);

  if (error) return new Response(JSON.stringify({ error: error.message }), { status: 500 });

  const round2 = (n: number) => Math.round(n * 100) / 100;
  const totals = (items ?? []).reduce(
    (acc, row) => ({
      gross: acc.gross + Number(row.line_subtotal_inr ?? 0),
      commission: acc.commission + Number(row.commission_inr ?? 0),
      platformFee: acc.platformFee + Number(row.seller_platform_fee_inr ?? 0),
      deliveryShare: acc.deliveryShare + Number(row.seller_delivery_share_inr ?? 0),
    }),
    { gross: 0, commission: 0, platformFee: 0, deliveryShare: 0 },
  );

  const netPayout = round2(totals.gross - totals.commission - totals.platformFee - totals.deliveryShare);
  const settlementNumber = `STL-${Date.now()}-${sellerId.slice(0, 6).toUpperCase()}`;

  const { data: settlement, error: insErr } = await adminClient
    .from('seller_settlements')
    .insert({
      settlement_number: settlementNumber,
      seller_id: sellerId,
      period_start: periodStart,
      period_end: periodEnd,
      gross_order_value_inr: round2(totals.gross),
      commissions_inr: round2(totals.commission),
      seller_platform_fees_inr: round2(totals.platformFee),
      seller_delivery_shares_inr: round2(totals.deliveryShare),
      net_payout_inr: netPayout,
      status: 'draft',
    })
    .select('*')
    .single();

  if (insErr) return new Response(JSON.stringify({ error: insErr.message }), { status: 500 });

  return new Response(JSON.stringify({ settlement, lineItemsCount: (items ?? []).length }), {
    status: 201,
    headers: { 'Content-Type': 'application/json' },
  });
});

// =============================================================================
// Supabase Edge Function: offer-reserve-capacity
// Atomically reserves dated-offer capacity in the common base unit via RPC
// `public.reserve_offer_capacity` with idempotency key protection.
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
    return new Response(JSON.stringify({ error: 'Unauthorized' }), {
      status: 401,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }

  const { offerId, variantId, unitsRequested, idempotencyKey, ttlMinutes } = (await req.json()) as {
    offerId?: string;
    variantId?: string;
    unitsRequested?: number;
    idempotencyKey?: string;
    ttlMinutes?: number;
  };

  if (!offerId || !variantId || !unitsRequested || !idempotencyKey) {
    return new Response(
      JSON.stringify({ error: 'offerId, variantId, unitsRequested, and idempotencyKey are required.' }),
      { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }

  const userClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_ANON_KEY') ?? '',
    { global: { headers: { Authorization: authHeader } } },
  );

  const { data, error } = await userClient.rpc('reserve_offer_capacity', {
    p_offer_id: offerId,
    p_variant_id: variantId,
    p_units: unitsRequested,
    p_idempotency_key: idempotencyKey,
    p_ttl_minutes: ttlMinutes ?? 15,
  });

  if (error) {
    return new Response(JSON.stringify({ error: error.message }), {
      status: 409,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }

  return new Response(JSON.stringify(data), {
    status: 200,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
});

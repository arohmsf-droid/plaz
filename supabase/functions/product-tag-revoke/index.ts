// =============================================================================
// Supabase Edge Function: product-tag-revoke
// Admin/Reviewer-only tag removal (§4):
//   - Removes ONLY the active tag (Base, Gold, or Organic)
//   - Product remains listed unless independently delisted
//   - Appends immutable record to public.product_tag_events with mandatory reason
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const userClient = createClient(supabaseUrl, Deno.env.get('SUPABASE_ANON_KEY') ?? '', {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  const adminClient = createClient(supabaseUrl, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '');
  const { data: roles } = await adminClient.from('user_roles').select('role').eq('user_id', user.id);
  const authorized = (roles ?? []).some((r) =>
    ['super_admin', 'admin', 'quality_inspector', 'verification_reviewer'].includes(r.role),
  );
  if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });

  const { productId, tagTier, reason } = (await req.json()) as {
    productId?: string;
    tagTier?: 'base' | 'gold' | 'organic';
    reason?: string;
  };
  if (!productId || !tagTier || !reason?.trim()) {
    return new Response(
      JSON.stringify({ error: 'productId, tagTier, and mandatory reason are required.' }),
      { status: 400, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }

  // Deactivate ONLY the tag — do NOT delist the product
  await adminClient
    .from('product_active_tags')
    .update({ is_active: false })
    .eq('product_id', productId)
    .eq('tag_tier', tagTier);

  if (tagTier === 'organic') {
    await adminClient
      .from('products')
      .update({ has_verified_organic_evidence: false })
      .eq('id', productId);
  }

  await adminClient.from('product_tag_events').insert({
    product_id: productId,
    tag_tier: tagTier,
    event_type: 'revoked',
    actor_user_id: user.id,
    reason: reason.trim(),
  });

  return new Response(
    JSON.stringify({ revoked: true, productId, tagTier, productListingPreserved: true }),
    { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
  );
});

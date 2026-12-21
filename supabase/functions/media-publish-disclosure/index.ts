// =============================================================================
// Supabase Edge Function: media-publish-disclosure
// Approves, publishes, or revokes redacted customer disclosure copies under
// verification-documents/<seller_id>/disclosures/.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const auth = await authorizeCronOrAdmin(req, ['super_admin', 'admin', 'verification_reviewer']);
  if (!auth.authorized || !auth.actorId) {
    return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
  }

  const { disclosureId, action, reason } = (await req.json()) as {
    disclosureId?: string;
    action?: 'publish' | 'revoke';
    reason?: string;
  };
  if (!disclosureId || !action) {
    return new Response(JSON.stringify({ error: 'disclosureId and action required.' }), { status: 400, headers: corsHeaders });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  if (action === 'revoke') {
    if (!reason?.trim()) {
      return new Response(JSON.stringify({ error: 'Revocation reason is mandatory.' }), { status: 400, headers: corsHeaders });
    }
    await adminClient
      .from('customer_disclosures')
      .update({
        status: 'revoked',
        revoked_by: auth.actorId,
        revoked_at: new Date().toISOString(),
        revocation_reason: reason.trim(),
      })
      .eq('id', disclosureId);

    await adminClient.from('audit_logs').insert({
      actor_user_id: auth.actorId,
      action: 'CUSTOMER_DISCLOSURE_REVOKED',
      entity_table: 'customer_disclosures',
      entity_id: disclosureId,
      after_state: { reason: reason.trim() },
    });
    return new Response(JSON.stringify({ revoked: true }), { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }

  // Publish path: DB trigger validate_customer_disclosure_source() also enforces integrity!
  const { data: updated, error } = await adminClient
    .from('customer_disclosures')
    .update({
      status: 'published',
      approved_by: auth.actorId,
      approved_at: new Date().toISOString(),
      published_at: new Date().toISOString(),
    })
    .eq('id', disclosureId)
    .select('id, status, disclosure_path')
    .single();

  if (error) {
    return new Response(JSON.stringify({ error: error.message }), { status: 409, headers: { ...corsHeaders, 'Content-Type': 'application/json' } });
  }

  await adminClient.from('audit_logs').insert({
    actor_user_id: auth.actorId,
    action: 'CUSTOMER_DISCLOSURE_PUBLISHED',
    entity_table: 'customer_disclosures',
    entity_id: disclosureId,
    after_state: { status: 'published', path: updated.disclosure_path },
  });

  return new Response(JSON.stringify({ published: true, disclosure: updated }), {
    status: 200,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
});

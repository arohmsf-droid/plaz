// =============================================================================
// Supabase Edge Function: recovery-sweep (Protected: CRON_SECRET or Admin JWT)
//   - Releases expired checkout reservations double-release-safely
//   - Flags overdue unaccepted fulfilment groups & alerts Admin Ops
//   - Expires stale parallel replacement offers & releases provisional holds
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const auth = await authorizeCronOrAdmin(req, ['super_admin', 'admin', 'ops_manager']);
  if (!auth.authorized) {
    return new Response(JSON.stringify({ error: 'Unauthorized: CRON_SECRET or admin role required.' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const nowIso = new Date().toISOString();

  // 1. Release expired checkout/provisional reservations atomically (FOR UPDATE SKIP LOCKED)
  const { data: releasedCount } = await adminClient.rpc('release_expired_offer_reservations');

  // 2. Escalate overdue pending fulfilment groups
  const { data: overdueGroups } = await adminClient
    .from('order_fulfilment_groups')
    .select('id, order_id, seller_id, allow_auto_replacement, required_tag_tier')
    .eq('acceptance_status', 'pending')
    .lte('seller_acceptance_deadline', nowIso);

  for (const grp of overdueGroups ?? []) {
    await adminClient
      .from('order_fulfilment_groups')
      .update({
        acceptance_status: 'recovery_in_progress',
        recovery_started_at: nowIso,
      })
      .eq('id', grp.id)
      .eq('acceptance_status', 'pending');

    await adminClient.from('seller_acceptance_reminders').insert({
      group_id: grp.id,
      seller_id: grp.seller_id,
      channel: 'in_app',
      reminder_stage: 'overdue_escalation',
    });
  }

  // 3. Expire timed-out parallel replacement offers
  const { data: expiredOffers } = await adminClient
    .from('replacement_offers')
    .select('id')
    .eq('status', 'sent')
    .lte('response_expires_at', nowIso);

  for (const ro of expiredOffers ?? []) {
    await adminClient.from('replacement_offers').update({ status: 'expired' }).eq('id', ro.id);
  }

  await adminClient.from('audit_logs').insert({
    actor_user_id: auth.actorId,
    action: 'RECOVERY_SWEEP',
    entity_table: 'order_fulfilment_groups',
    after_state: {
      mode: auth.mode,
      releasedExpiredReservations: releasedCount ?? 0,
      escalatedGroups: (overdueGroups ?? []).length,
      expiredReplacementOffers: (expiredOffers ?? []).length,
    },
  });

  return new Response(
    JSON.stringify({
      releasedExpiredReservations: releasedCount ?? 0,
      escalatedGroups: (overdueGroups ?? []).length,
      expiredReplacementOffers: (expiredOffers ?? []).length,
      ranAt: nowIso,
    }),
    { status: 200, headers: { 'Content-Type': 'application/json' } },
  );
});

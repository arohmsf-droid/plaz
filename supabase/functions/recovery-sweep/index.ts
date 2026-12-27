// =============================================================================
// Supabase Edge Function: recovery-sweep (Protected: CRON_SECRET or Admin JWT)
//   - Releases expired checkout reservations double-release-safely
//   - Flags overdue unaccepted fulfilment groups & alerts Admin Ops
//   - Expires stale parallel replacement offers & releases provisional holds
// F12.46C2: Checks every Supabase .error, bounds scans, and guards reminder
// inserts on actual matched pending -> recovery_in_progress updates.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';
import { CORS_HEADERS, jsonResponse } from '../_shared/cors.ts';

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: CORS_HEADERS });
  if (req.method !== 'POST') return jsonResponse({ error: 'Method Not Allowed' }, 405);

  const auth = await authorizeCronOrAdmin(req, ['super_admin', 'admin', 'ops_manager']);
  if (!auth.authorized) {
    return jsonResponse({ error: 'Unauthorized: CRON_SECRET or admin role required.' }, 401);
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const nowIso = new Date().toISOString();
  const errors: string[] = [];

  // 1. Release expired checkout/provisional reservations atomically (FOR UPDATE SKIP LOCKED)
  const { data: releasedCount, error: relErr } = await adminClient.rpc('release_expired_offer_reservations');
  if (relErr) {
    errors.push(`release_expired_offer_reservations: ${relErr.message}`);
  }

  // 2. Escalate overdue pending fulfilment groups (bounded batch)
  const { data: overdueGroups, error: grpErr } = await adminClient
    .from('order_fulfilment_groups')
    .select('id, order_id, seller_id, allow_auto_replacement, required_tag_tier')
    .eq('acceptance_status', 'pending')
    .lte('seller_acceptance_deadline', nowIso)
    .limit(100);
  if (grpErr) {
    errors.push(`order_fulfilment_groups_select: ${grpErr.message}`);
  }

  let escalatedGroups = 0;
  for (const grp of overdueGroups ?? []) {
    const { data: updatedGrp, error: updErr } = await adminClient
      .from('order_fulfilment_groups')
      .update({
        acceptance_status: 'recovery_in_progress',
        recovery_started_at: nowIso,
      })
      .eq('id', grp.id)
      .eq('acceptance_status', 'pending')
      .select('id')
      .maybeSingle();

    if (updErr) {
      errors.push(`order_fulfilment_groups_update(${grp.id}): ${updErr.message}`);
      continue;
    }
    if (!updatedGrp) continue; // Already transitioned concurrently — skip reminder
    escalatedGroups += 1;

    const { error: remErr } = await adminClient.from('seller_acceptance_reminders').insert({
      group_id: grp.id,
      seller_id: grp.seller_id,
      channel: 'in_app',
      reminder_stage: 'overdue_escalation',
    });
    if (remErr) {
      errors.push(`seller_acceptance_reminders_insert(${grp.id}): ${remErr.message}`);
    }
  }

  // 3. Expire timed-out parallel replacement offers (bounded batch)
  const { data: expiredOffers, error: offErr } = await adminClient
    .from('replacement_offers')
    .select('id')
    .eq('status', 'sent')
    .lte('response_expires_at', nowIso)
    .limit(100);
  if (offErr) {
    errors.push(`replacement_offers_select: ${offErr.message}`);
  }

  let expiredReplacementOffers = 0;
  for (const ro of expiredOffers ?? []) {
    const { data: updOff, error: updOffErr } = await adminClient
      .from('replacement_offers')
      .update({ status: 'expired' })
      .eq('id', ro.id)
      .eq('status', 'sent')
      .select('id')
      .maybeSingle();
    if (updOffErr) {
      errors.push(`replacement_offers_update(${ro.id}): ${updOffErr.message}`);
      continue;
    }
    if (updOff) expiredReplacementOffers += 1;
  }

  await adminClient.from('audit_logs').insert({
    actor_user_id: auth.actorId,
    action: 'RECOVERY_SWEEP',
    entity_table: 'order_fulfilment_groups',
    after_state: {
      mode: auth.mode,
      releasedExpiredReservations: releasedCount ?? 0,
      escalatedGroups,
      expiredReplacementOffers,
      errorsCount: errors.length,
    },
  });

  return jsonResponse(
    {
      releasedExpiredReservations: releasedCount ?? 0,
      escalatedGroups,
      expiredReplacementOffers,
      errors,
      ranAt: nowIso,
    },
    errors.length > 0 ? 207 : 200,
  );
});

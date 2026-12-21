// =============================================================================
// Supabase Edge Function: media-legal-erase-worker
// Protected by CRON_SECRET or super_admin JWT. Drains `storage_legal_erase`
// jobs from public.background_jobs, deletes target Storage objects (originals,
// thumbnails, and disclosures), stamps storage_object_erased_at, and audits!
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const auth = await authorizeCronOrAdmin(req, ['super_admin']);
  if (!auth.authorized) {
    return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401 });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const { data: jobs } = await adminClient
    .from('background_jobs')
    .select('id, payload_json, attempts, max_attempts')
    .eq('job_type', 'storage_legal_erase')
    .eq('status', 'queued')
    .limit(25);

  let erased = 0;
  let failed = 0;

  for (const job of jobs ?? []) {
    const p = job.payload_json as { table: string; id: string; bucket: string; path: string; order_ref: string };
    await adminClient
      .from('background_jobs')
      .update({ status: 'running', started_at: new Date().toISOString(), attempts: job.attempts + 1 })
      .eq('id', job.id);

    const { error: rmErr } = await adminClient.storage.from(p.bucket).remove([p.path]);
    if (rmErr) {
      failed++;
      await adminClient
        .from('background_jobs')
        .update({
          status: job.attempts + 1 >= job.max_attempts ? 'dead_letter' : 'queued',
          last_error: rmErr.message,
        })
        .eq('id', job.id);
      continue;
    }

    await adminClient
      .from('background_jobs')
      .update({ status: 'succeeded', finished_at: new Date().toISOString() })
      .eq('id', job.id);

    const allowedTables = ['seller_documents', 'lab_reports', 'quality_inspections', 'seller_media', 'customer_disclosures'];
    if (allowedTables.includes(p.table)) {
      const { count: remaining, error: remErr } = await adminClient
        .from('background_jobs')
        .select('id', { count: 'exact', head: true })
        .eq('job_type', 'storage_legal_erase')
        .in('status', ['queued', 'running'])
        .eq('payload_json->>table', p.table)
        .eq('payload_json->>id', p.id);

      if (!remErr && remaining === 0) {
        await adminClient
          .from(p.table)
          .update({ storage_object_erased_at: new Date().toISOString() })
          .eq('id', p.id);
      }
    }

    await adminClient.from('audit_logs').insert({
      actor_user_id: auth.actorId,
      action: 'STORAGE_OBJECT_LEGALLY_ERASED',
      entity_table: p.table,
      entity_id: p.id,
      after_state: { bucket: p.bucket, path: p.path, order_ref: p.order_ref },
    });
    erased++;
  }

  return new Response(JSON.stringify({ processed: (jobs ?? []).length, erased, failed }), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  });
});

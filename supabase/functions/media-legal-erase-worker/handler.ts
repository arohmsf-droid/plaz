// =============================================================================
// Core handler: media-legal-erase-worker
// Protected by CRON_SECRET or super_admin JWT. Claims `storage_legal_erase`
// jobs atomically via `public.claim_background_jobs()` (FOR UPDATE SKIP LOCKED),
// deletes target Storage objects across all 7 evidence/media tables (including
// `product_images` and `order_evidence`), stamps `storage_object_erased_at`
// only when zero remaining jobs exist for (table, id), and audits every outcome.
// NOTE: `claim_background_jobs()` already increments `attempts` — do NOT
// increment it a second time inside this worker!
// =============================================================================
import type { AdminClientLike, BackgroundJobRow, CronOrAdminAuthResult } from '../_shared/types.ts';

export const ALLOWED_ERASURE_TABLES = [
  'seller_documents',
  'lab_reports',
  'quality_inspections',
  'seller_media',
  'customer_disclosures',
  'product_images',
  'order_evidence',
] as const;

export const ALLOWED_ERASURE_BUCKETS = [
  'product-images',
  'product-media-staging',
  'seller-media',
  'order-evidence',
  'identity-documents',
  'verification-documents',
  'seller-kyc-docs',
  'lab-reports',
  'inspection-evidence',
  'proof-of-delivery',
] as const;

export interface EraseWorkerDeps {
  authorize: (req: Request) => Promise<CronOrAdminAuthResult>;
  createAdminClient: () => AdminClientLike;
  workerId?: string;
  now?: () => Date;
  batchLimit?: number;
  leaseSeconds?: number;
}

interface ErasePayload {
  table?: string;
  id?: string;
  bucket?: string;
  path?: string;
  order_ref?: string;
}

const WORKER_CORS_HEADERS: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-secret',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...WORKER_CORS_HEADERS, 'Content-Type': 'application/json' },
  });
}

export async function handleMediaLegalEraseWorker(
  req: Request,
  deps: EraseWorkerDeps,
): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: WORKER_CORS_HEADERS });
  if (req.method !== 'POST') return json({ error: 'Method Not Allowed' }, 405);

  const auth = await deps.authorize(req);
  if (!auth.authorized) {
    return json({ error: 'Unauthorized' }, 401);
  }

  const adminClient = deps.createAdminClient();
  const nowFn = deps.now ?? (() => new Date());
  const now = nowFn();
  const nowIso = now.toISOString();
  const workerId = deps.workerId ?? `media-legal-erase-worker-${now.getTime()}`;
  const limit = Math.max(1, Math.min(deps.batchLimit ?? 25, 100));
  const leaseSeconds = Math.max(30, Math.min(deps.leaseSeconds ?? 300, 3600));

  const { data: claimedData, error: claimErr } = await adminClient.rpc('claim_background_jobs', {
    p_job_type: 'storage_legal_erase',
    p_limit: limit,
    p_worker_id: workerId,
    p_lease_seconds: leaseSeconds,
  });

  if (claimErr) {
    return json({ error: `Failed to claim jobs: ${claimErr.message}` }, 500);
  }

  const jobs = (Array.isArray(claimedData) ? claimedData : []) as BackgroundJobRow[];
  let erased = 0;
  let failed = 0;
  let deadLettered = 0;

  for (const job of jobs) {
    const p = (job.payload_json ?? {}) as ErasePayload;
    const attempt = job.attempts; // Already incremented by claim_background_jobs()
    const maxAttempts = job.max_attempts || 5;

    const validTable = Boolean(
      p.table && (ALLOWED_ERASURE_TABLES as readonly string[]).includes(p.table),
    );
    const validBucket = Boolean(
      p.bucket && (ALLOWED_ERASURE_BUCKETS as readonly string[]).includes(p.bucket),
    );
    const validPath = Boolean(p.path && p.path.trim().length > 0 && !p.path.includes('..'));

    if (!validTable || !validBucket || !validPath || !p.id) {
      deadLettered++;
      failed++;
      const reason = 'Malformed storage_legal_erase payload (table/bucket/path/id failed allowlist)';
      await adminClient
        .from('background_jobs')
        .update({
          status: 'dead_letter',
          last_error: reason,
          locked_by: null,
          lease_expires_at: null,
          finished_at: nowFn().toISOString(),
        })
        .eq('id', job.id);

      await adminClient.from('audit_logs').insert({
        actor_user_id: auth.actorId,
        action: 'STORAGE_LEGAL_ERASE_DEAD_LETTER',
        entity_table: p.table ?? 'unknown',
        entity_id: p.id ?? job.id,
        after_state: { job_id: job.id, error: reason, order_ref: p.order_ref ?? null },
      });
      continue;
    }

    const { error: rmErr } = await adminClient.storage.from(p.bucket!).remove([p.path!]);
    if (rmErr) {
      failed++;
      const isDeadLetter = attempt >= maxAttempts;
      if (isDeadLetter) deadLettered++;
      const backoffMs = Math.pow(2, attempt) * 60_000;
      const nextScheduled = new Date(nowFn().getTime() + backoffMs).toISOString();

      await adminClient
        .from('background_jobs')
        .update({
          status: isDeadLetter ? 'dead_letter' : 'failed',
          scheduled_for: isDeadLetter ? nowIso : nextScheduled,
          last_error: rmErr.message,
          locked_by: null,
          lease_expires_at: null,
        })
        .eq('id', job.id);

      await adminClient.from('audit_logs').insert({
        actor_user_id: auth.actorId,
        action: isDeadLetter
          ? 'STORAGE_LEGAL_ERASE_DEAD_LETTER'
          : 'STORAGE_LEGAL_ERASE_RETRY_SCHEDULED',
        entity_table: p.table!,
        entity_id: p.id,
        after_state: {
          job_id: job.id,
          attempt,
          max_attempts: maxAttempts,
          bucket: p.bucket,
          path: p.path,
          order_ref: p.order_ref ?? null,
          error: rmErr.message,
          next_scheduled_for: isDeadLetter ? null : nextScheduled,
        },
      });
      continue;
    }

    await adminClient
      .from('background_jobs')
      .update({
        status: 'succeeded',
        finished_at: nowFn().toISOString(),
        locked_by: null,
        lease_expires_at: null,
      })
      .eq('id', job.id);

    // Stamp storage_object_erased_at only when zero remaining active/retryable jobs exist
    const { count: remaining, error: remErr } = await adminClient
      .from('background_jobs')
      .select('id', { count: 'exact', head: true })
      .eq('job_type', 'storage_legal_erase')
      .in('status', ['queued', 'running', 'failed'])
      .eq('payload_json->>table', p.table!)
      .eq('payload_json->>id', p.id);

    if (!remErr && remaining === 0) {
      await adminClient
        .from(p.table!)
        .update({ storage_object_erased_at: nowFn().toISOString() })
        .eq('id', p.id);
    }

    await adminClient.from('audit_logs').insert({
      actor_user_id: auth.actorId,
      action: 'STORAGE_OBJECT_LEGALLY_ERASED',
      entity_table: p.table!,
      entity_id: p.id,
      after_state: {
        job_id: job.id,
        worker_id: workerId,
        bucket: p.bucket,
        path: p.path,
        order_ref: p.order_ref ?? null,
      },
    });
    erased++;
  }

  return json({ processed: jobs.length, erased, failed, deadLettered, workerId }, 200);
}

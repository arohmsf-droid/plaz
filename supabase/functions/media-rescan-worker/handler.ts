// =============================================================================
// Core handler: media-rescan-worker (F12.46C2 — F46C1-P1-04)
// Protected by constant-time CRON_SECRET or admin JWT.
// Claims `media_rescan` jobs atomically via `public.claim_background_jobs()`
// and fails closed cleanly when malware scanner config/service is unavailable.
// =============================================================================
import type { AdminClientLike, BackgroundJobRow, CronOrAdminAuthResult } from '../_shared/types.ts';

export interface MediaRescanWorkerDeps {
  authorize: (req: Request) => Promise<CronOrAdminAuthResult>;
  createAdminClient: () => AdminClientLike;
  scanObject?: (bucket: string, path: string) => Promise<{
    scanStatus: 'clean' | 'quarantined' | 'scan_failed';
    checksum?: string | null;
    error?: string;
  }>;
  workerId?: string;
  now?: () => Date;
  batchLimit?: number;
  leaseSeconds?: number;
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

export async function handleMediaRescanWorker(
  req: Request,
  deps: MediaRescanWorkerDeps,
): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: WORKER_CORS_HEADERS });
  if (req.method !== 'POST') return json({ error: 'Method Not Allowed' }, 405);

  const auth = await deps.authorize(req);
  if (!auth.authorized) {
    return json({ error: 'Unauthorized: CRON_SECRET or admin role required.' }, 401);
  }

  const adminClient = deps.createAdminClient();
  const now = (deps.now ?? (() => new Date()))();
  const workerId = deps.workerId ?? `media-rescan-worker-${now.getTime()}`;
  const limit = Math.max(1, Math.min(deps.batchLimit ?? 25, 100));
  const leaseSeconds = Math.max(30, Math.min(deps.leaseSeconds ?? 300, 3600));

  const { data: claimedData, error: claimErr } = await adminClient.rpc('claim_background_jobs', {
    p_job_type: 'media_rescan',
    p_worker_id: workerId,
    p_limit: limit,
    p_lease_seconds: leaseSeconds,
  });
  if (claimErr) {
    return json({ error: claimErr.message }, 500);
  }

  const jobs = (claimedData ?? []) as BackgroundJobRow[];
  let completed = 0;
  let failed = 0;
  let quarantined = 0;

  for (const job of jobs) {
    const payload = (job.payload_json ?? {}) as { bucket?: string; path?: string; table?: string; record_id?: string };
    if (!payload.bucket || !payload.path || !deps.scanObject) {
      failed += 1;
      await adminClient.rpc('complete_background_job', {
        p_job_id: job.id,
        p_worker_id: workerId,
        p_status: 'failed',
        p_last_error: !deps.scanObject ? 'Malware scanner not configured (fail-closed).' : 'Missing bucket/path payload.',
      });
      continue;
    }
    try {
      const scanRes = await deps.scanObject(payload.bucket, payload.path);
      if (scanRes.scanStatus === 'quarantined') {
        quarantined += 1;
        await adminClient.rpc('complete_background_job', {
          p_job_id: job.id,
          p_worker_id: workerId,
          p_status: 'completed',
          p_last_error: null,
        });
      } else if (scanRes.scanStatus === 'clean') {
        completed += 1;
        await adminClient.rpc('complete_background_job', {
          p_job_id: job.id,
          p_worker_id: workerId,
          p_status: 'completed',
          p_last_error: null,
        });
      } else {
        failed += 1;
        await adminClient.rpc('complete_background_job', {
          p_job_id: job.id,
          p_worker_id: workerId,
          p_status: 'failed',
          p_last_error: scanRes.error ?? 'Scanner returned scan_failed.',
        });
      }
    } catch (err) {
      failed += 1;
      await adminClient.rpc('complete_background_job', {
        p_job_id: job.id,
        p_worker_id: workerId,
        p_status: 'failed',
        p_last_error: err instanceof Error ? err.message : 'Unexpected rescan failure.',
      });
    }
  }

  return json({ claimed: jobs.length, completed, quarantined, failed, ranAt: now.toISOString() }, 200);
}

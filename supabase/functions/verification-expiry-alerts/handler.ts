// =============================================================================
// Core handler: verification-expiry-alerts
// Protected by CRON_SECRET or verified admin/inspector/reviewer JWT.
// Deduplicates alerts deterministically by (entity, id, expires_at, warning_bucket)
// using `public.background_jobs` unique partial index `uq_background_jobs_active_dedup`
// so repeated or concurrent daily runs never emit duplicate notifications.
// =============================================================================
import type { AdminClientLike, CronOrAdminAuthResult } from '../_shared/types.ts';

export type ExpiryWarningBucket = 'expired' | '7d' | '14d' | '30d';

export function computeWarningBucket(expiresAt: string, now: Date): ExpiryWarningBucket | null {
  const expMs = Date.parse(expiresAt.length === 10 ? `${expiresAt}T00:00:00Z` : expiresAt);
  if (Number.isNaN(expMs)) return null;
  const daysRemaining = Math.ceil((expMs - now.getTime()) / 86_400_000);
  if (daysRemaining <= 0) return 'expired';
  if (daysRemaining <= 7) return '7d';
  if (daysRemaining <= 14) return '14d';
  if (daysRemaining <= 30) return '30d';
  return null;
}

export function buildExpiryDedupKey(
  entity: string,
  id: string,
  expiresAt: string,
  bucket: ExpiryWarningBucket,
): string {
  const datePart = expiresAt.slice(0, 10);
  return `${entity}:${id}:${datePart}:${bucket}`;
}

export interface VerificationExpiryDeps {
  authorize: (req: Request) => Promise<CronOrAdminAuthResult>;
  createAdminClient: () => AdminClientLike;
  now?: () => Date;
}

interface AlertCandidate {
  entity: 'seller_document' | 'lab_report' | 'awarded_verification_badge';
  id: string;
  userId: string;
  expiresAt: string;
  bucket: ExpiryWarningBucket;
  dedupKey: string;
  title: string;
  body: string;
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

export async function handleVerificationExpiryAlerts(
  req: Request,
  deps: VerificationExpiryDeps,
): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response(null, { status: 204, headers: WORKER_CORS_HEADERS });
  if (req.method !== 'POST') return json({ error: 'Method Not Allowed' }, 405);

  const auth = await deps.authorize(req);
  if (!auth.authorized) {
    return json({ error: 'Unauthorized: CRON_SECRET or reviewer role required.' }, 401);
  }

  const now = (deps.now ?? (() => new Date()))();
  const horizon = new Date(now.getTime() + 30 * 86_400_000);
  const horizonDate = horizon.toISOString().slice(0, 10);
  const adminClient = deps.createAdminClient();

  const [docsRes, labsRes, badgesRes] = await Promise.all([
    adminClient
      .from('seller_documents')
      .select('id, document_type, expires_at, sellers!inner(user_id, business_name)')
      .eq('status', 'approved')
      .lte('expires_at', horizonDate),
    adminClient
      .from('lab_reports')
      .select('id, report_number, expires_at, sellers!inner(user_id, business_name)')
      .eq('status', 'approved')
      .lte('expires_at', horizonDate),
    adminClient
      .from('awarded_verification_badges')
      .select('id, expires_at, sellers!inner(user_id, business_name), verification_badges!inner(name)')
      .eq('status', 'approved')
      .lte('expires_at', horizon.toISOString()),
  ]);

  if (docsRes.error || labsRes.error || badgesRes.error) {
    return json(
      {
        error: 'Failed to query expiring verification records',
        details: [docsRes.error?.message, labsRes.error?.message, badgesRes.error?.message].filter(Boolean),
      },
      500,
    );
  }

  const docs = (docsRes.data ?? []) as Array<Record<string, unknown>>;
  const labs = (labsRes.data ?? []) as Array<Record<string, unknown>>;
  const badges = (badgesRes.data ?? []) as Array<Record<string, unknown>>;

  const candidates: AlertCandidate[] = [];

  for (const doc of docs) {
    const expiresAt = String(doc.expires_at ?? '');
    const bucket = computeWarningBucket(expiresAt, now);
    if (!bucket) continue;
    const s = doc.sellers as { user_id: string; business_name: string };
    const id = String(doc.id);
    candidates.push({
      entity: 'seller_document',
      id,
      userId: s.user_id,
      expiresAt,
      bucket,
      dedupKey: buildExpiryDedupKey('seller_document', id, expiresAt, bucket),
      title: bucket === 'expired' ? 'Compliance document expired' : 'Compliance document expiring soon',
      body: `${doc.document_type} for ${s.business_name} ${bucket === 'expired' ? 'expired on' : 'expires on'} ${expiresAt.slice(0, 10)}. Please upload a renewed document.`,
    });
  }

  for (const lab of labs) {
    const expiresAt = String(lab.expires_at ?? '');
    const bucket = computeWarningBucket(expiresAt, now);
    if (!bucket) continue;
    const s = lab.sellers as { user_id: string; business_name: string };
    const id = String(lab.id);
    candidates.push({
      entity: 'lab_report',
      id,
      userId: s.user_id,
      expiresAt,
      bucket,
      dedupKey: buildExpiryDedupKey('lab_report', id, expiresAt, bucket),
      title: bucket === 'expired' ? 'Lab report expired' : 'Lab report expiring soon',
      body: `Lab report #${lab.report_number} for ${s.business_name} ${bucket === 'expired' ? 'expired on' : 'expires on'} ${expiresAt.slice(0, 10)}.`,
    });
  }

  for (const badge of badges) {
    const expiresAt = String(badge.expires_at ?? '');
    const bucket = computeWarningBucket(expiresAt, now);
    if (!bucket) continue;
    const s = badge.sellers as { user_id: string; business_name: string };
    const b = badge.verification_badges as { name: string };
    const id = String(badge.id);
    candidates.push({
      entity: 'awarded_verification_badge',
      id,
      userId: s.user_id,
      expiresAt,
      bucket,
      dedupKey: buildExpiryDedupKey('awarded_verification_badge', id, expiresAt, bucket),
      title: bucket === 'expired' ? 'Verification badge expired' : 'Verification badge nearing expiry',
      body: `Badge "${b.name}" for ${s.business_name} ${bucket === 'expired' ? 'expired on' : 'expires on'} ${expiresAt.slice(0, 10)}.`,
    });
  }

  let created = 0;
  let skippedDuplicates = 0;
  let failed = 0;

  for (const c of candidates) {
    // Atomic dedup claim backed by uq_background_jobs_active_dedup (job_type, dedup_key)
    const claimRes = await adminClient
      .from('background_jobs')
      .insert({
        job_type: 'verification_expiry_alert',
        dedup_key: c.dedupKey,
        status: 'running',
        attempts: 1,
        max_attempts: 3,
        started_at: now.toISOString(),
        payload_json: {
          entity: c.entity,
          id: c.id,
          expires_at: c.expiresAt.slice(0, 10),
          warning_bucket: c.bucket,
          user_id: c.userId,
        },
      })
      .select('id')
      .single();

    if (claimRes.error) {
      const isDuplicate =
        claimRes.error.code === '23505' || /duplicate key|unique constraint/i.test(claimRes.error.message);
      if (isDuplicate) {
        skippedDuplicates++;
        continue;
      }
      failed++;
      continue;
    }

    const jobId = claimRes.data?.id ? String(claimRes.data.id) : null;
    const notifRes = await adminClient.from('notifications').insert({
      user_id: c.userId,
      channel: 'in_app',
      title: c.title,
      body: c.body,
      data_json: {
        entity: c.entity,
        id: c.id,
        expires_at: c.expiresAt.slice(0, 10),
        warning_bucket: c.bucket,
        dedup_key: c.dedupKey,
      },
    });

    if (notifRes.error) {
      failed++;
      if (jobId) {
        await adminClient
          .from('background_jobs')
          .update({
            status: 'failed',
            last_error: notifRes.error.message,
            locked_by: null,
            lease_expires_at: null,
          })
          .eq('id', jobId);
      }
      continue;
    }

    if (jobId) {
      await adminClient
        .from('background_jobs')
        .update({ status: 'succeeded', finished_at: now.toISOString() })
        .eq('id', jobId);
    }
    created++;
  }

  return json(
    {
      created,
      skippedDuplicates,
      failed,
      candidates: candidates.length,
      docs: docs.length,
      labs: labs.length,
      badges: badges.length,
    },
    failed > 0 && created === 0 ? 500 : 200,
  );
}

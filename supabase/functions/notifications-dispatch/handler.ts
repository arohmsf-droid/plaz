// =============================================================================
// Core handler: notifications-dispatch
// Protected by CRON_SECRET or verified admin/ops/support JWT.
// Supports:
//   1. Single-message idempotent dispatch ({ channel, to, subject?, message, idempotencyKey? })
//   2. Queue-drain worker mode ({ drainQueue: true, limit? }) using claim_background_jobs()
// Never sends live unless NOTIFICATIONS_LIVE_ENABLED=true + provider + credentials.
// Logs masked failures, retries with exponential backoff, and dead-letters exhaustions.
// =============================================================================
import {
  maskRecipient,
  resolveNotificationAdapter,
  type FetchLike,
  type NotificationAdapter,
  type NotificationChannel,
} from '../_shared/notification-adapters.ts';
import type {
  AdminClientLike,
  BackgroundJobRow,
  CronOrAdminAuthResult,
  EnvReader,
} from '../_shared/types.ts';

const VALID_CHANNELS: readonly NotificationChannel[] = ['email', 'sms', 'push'];
const DEFAULT_MAX_ATTEMPTS = 3;

export interface NotificationsDispatchDeps {
  authorize: (req: Request) => Promise<CronOrAdminAuthResult>;
  createAdminClient: () => AdminClientLike;
  getEnv: EnvReader;
  fetchImpl?: FetchLike;
  resolveAdapter?: (channel: NotificationChannel) => NotificationAdapter;
  now?: () => Date;
  workerId?: string;
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'Content-Type': 'application/json' },
  });
}

async function computeDedupKey(
  channel: NotificationChannel,
  to: string,
  subject: string | undefined,
  message: string,
  supplied?: string,
): Promise<string> {
  if (supplied?.trim()) return supplied.trim();
  const data = new TextEncoder().encode(`${channel}|${to.trim()}|${subject ?? ''}|${message}`);
  const digest = await crypto.subtle.digest('SHA-256', data);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

export async function handleNotificationsDispatch(
  req: Request,
  deps: NotificationsDispatchDeps,
): Promise<Response> {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const auth = await deps.authorize(req);
  if (!auth.authorized) {
    return json({ error: 'Unauthorized: CRON_SECRET or authorized staff role required.' }, 401);
  }

  let body: {
    drainQueue?: boolean;
    limit?: number;
    channel?: NotificationChannel;
    to?: string;
    subject?: string;
    message?: string;
    idempotencyKey?: string;
    metadata?: Record<string, unknown>;
  };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  const adminClient = deps.createAdminClient();
  const nowFn = deps.now ?? (() => new Date());
  const adapterFor =
    deps.resolveAdapter ??
    ((ch: NotificationChannel) => resolveNotificationAdapter(ch, deps.getEnv, deps.fetchImpl));

  // Mode 1: Drain queued `notification_dispatch` jobs safely via SKIP LOCKED RPC
  if (body.drainQueue) {
    const workerId = deps.workerId ?? `notifications-dispatch-${nowFn().getTime()}`;
    const limit = Math.max(1, Math.min(body.limit ?? 25, 100));
    const { data: claimed, error: claimErr } = await adminClient.rpc('claim_background_jobs', {
      p_job_type: 'notification_dispatch',
      p_limit: limit,
      p_worker_id: workerId,
      p_lease_seconds: 120,
    });
    if (claimErr) {
      return json({ error: `Failed to claim notification jobs: ${claimErr.message}` }, 500);
    }

    const jobs = (Array.isArray(claimed) ? claimed : []) as BackgroundJobRow[];
    let sent = 0;
    let disabled = 0;
    let failed = 0;
    let deadLettered = 0;

    for (const job of jobs) {
      const p = job.payload_json as {
        channel?: NotificationChannel;
        to?: string;
        subject?: string;
        message?: string;
        metadata?: Record<string, unknown>;
      };
      const ch = p.channel;
      if (!ch || !VALID_CHANNELS.includes(ch) || !p.to || !p.message) {
        failed++;
        deadLettered++;
        await adminClient
          .from('background_jobs')
          .update({
            status: 'dead_letter',
            last_error: 'Malformed notification_dispatch payload',
            locked_by: null,
            lease_expires_at: null,
            finished_at: nowFn().toISOString(),
          })
          .eq('id', job.id);
        continue;
      }

      const adapter = adapterFor(ch);
      const res = await adapter.send({
        channel: ch,
        to: p.to,
        subject: p.subject,
        message: p.message,
        idempotencyKey: job.dedup_key ?? job.id,
        metadata: p.metadata,
      });

      if (res.status === 'sent') {
        sent++;
        await adminClient
          .from('background_jobs')
          .update({
            status: 'succeeded',
            finished_at: nowFn().toISOString(),
            locked_by: null,
            lease_expires_at: null,
          })
          .eq('id', job.id);
        await adminClient.from('audit_logs').insert({
          actor_user_id: auth.actorId,
          action: 'NOTIFICATION_DISPATCHED',
          entity_table: 'background_jobs',
          entity_id: job.id,
          after_state: {
            channel: ch,
            provider: res.provider,
            recipient: maskRecipient(ch, p.to),
            external_id: res.externalId ?? null,
          },
        });
      } else if (res.status === 'disabled') {
        disabled++;
        // Release back to queued without dead-lettering so enabling the provider drains cleanly
        const backoffMs = 15 * 60_000;
        await adminClient
          .from('background_jobs')
          .update({
            status: 'queued',
            attempts: Math.max(0, job.attempts - 1),
            scheduled_for: new Date(nowFn().getTime() + backoffMs).toISOString(),
            last_error: res.error ?? 'provider_disabled',
            locked_by: null,
            lease_expires_at: null,
          })
          .eq('id', job.id);
      } else {
        failed++;
        const isDeadLetter = !res.retryable || job.attempts >= (job.max_attempts || DEFAULT_MAX_ATTEMPTS);
        if (isDeadLetter) deadLettered++;
        const backoffMs = Math.pow(2, job.attempts) * 60_000;
        await adminClient
          .from('background_jobs')
          .update({
            status: isDeadLetter ? 'dead_letter' : 'failed',
            scheduled_for: isDeadLetter
              ? nowFn().toISOString()
              : new Date(nowFn().getTime() + backoffMs).toISOString(),
            last_error: res.error ?? 'dispatch_failed',
            locked_by: null,
            lease_expires_at: null,
          })
          .eq('id', job.id);
        await adminClient.from('audit_logs').insert({
          actor_user_id: auth.actorId,
          action: isDeadLetter ? 'NOTIFICATION_DISPATCH_DEAD_LETTER' : 'NOTIFICATION_DISPATCH_RETRY_SCHEDULED',
          entity_table: 'background_jobs',
          entity_id: job.id,
          after_state: {
            channel: ch,
            provider: res.provider,
            recipient: maskRecipient(ch, p.to),
            attempt: job.attempts,
            retryable: res.retryable,
            error: res.error ?? 'dispatch_failed',
          },
        });
      }
    }

    return json({ processed: jobs.length, sent, disabled, failed, deadLettered, workerId }, 200);
  }

  // Mode 2: Single message dispatch with idempotency via background_jobs.dedup_key
  if (!body.channel || !VALID_CHANNELS.includes(body.channel)) {
    return json({ error: 'channel must be one of: email, sms, push' }, 400);
  }
  if (!body.to?.trim() || !body.message?.trim()) {
    return json({ error: 'to and message are required' }, 400);
  }

  const dedupKey = await computeDedupKey(
    body.channel,
    body.to,
    body.subject,
    body.message,
    body.idempotencyKey,
  );
  const nowIso = nowFn().toISOString();
  const adapter = adapterFor(body.channel);

  const claimRes = await adminClient
    .from('background_jobs')
    .insert({
      job_type: 'notification_dispatch',
      dedup_key: dedupKey,
      status: 'running',
      attempts: 1,
      max_attempts: DEFAULT_MAX_ATTEMPTS,
      started_at: nowIso,
      payload_json: {
        channel: body.channel,
        to: body.to.trim(),
        subject: body.subject ?? null,
        message: body.message,
        metadata: body.metadata ?? {},
      },
    })
    .select('id')
    .single();

  if (claimRes.error) {
    const isDuplicate =
      claimRes.error.code === '23505' || /duplicate key|unique constraint/i.test(claimRes.error.message);
    if (isDuplicate) {
      return json({ dispatched: false, idempotent: true, dedupKey }, 200);
    }
    return json({ error: `Failed to record dispatch job: ${claimRes.error.message}` }, 500);
  }

  const jobId = claimRes.data?.id ? String(claimRes.data.id) : null;
  const result = await adapter.send({
    channel: body.channel,
    to: body.to.trim(),
    subject: body.subject,
    message: body.message,
    idempotencyKey: dedupKey,
    metadata: body.metadata,
  });

  if (result.status === 'sent') {
    if (jobId) {
      await adminClient
        .from('background_jobs')
        .update({ status: 'succeeded', finished_at: nowFn().toISOString() })
        .eq('id', jobId);
    }
    await adminClient.from('audit_logs').insert({
      actor_user_id: auth.actorId,
      action: 'NOTIFICATION_DISPATCHED',
      entity_table: 'background_jobs',
      entity_id: jobId ?? dedupKey,
      after_state: {
        channel: body.channel,
        provider: result.provider,
        recipient: maskRecipient(body.channel, body.to),
        external_id: result.externalId ?? null,
        dedup_key: dedupKey,
      },
    });
    return json(
      { dispatched: true, provider: result.provider, externalId: result.externalId ?? null, dedupKey },
      200,
    );
  }

  if (result.status === 'disabled') {
    if (jobId) {
      await adminClient
        .from('background_jobs')
        .update({
          status: 'queued',
          attempts: 0,
          last_error: result.error ?? 'provider_disabled',
        })
        .eq('id', jobId);
    }
    return json(
      {
        dispatched: false,
        queued: true,
        provider: result.provider,
        reason: result.error ?? 'provider_disabled',
        dedupKey,
      },
      202,
    );
  }

  const isDeadLetter = !result.retryable;
  if (jobId) {
    const backoffMs = 2 * 60_000;
    await adminClient
      .from('background_jobs')
      .update({
        status: isDeadLetter ? 'dead_letter' : 'failed',
        scheduled_for: isDeadLetter
          ? nowIso
          : new Date(nowFn().getTime() + backoffMs).toISOString(),
        last_error: result.error ?? 'dispatch_failed',
      })
      .eq('id', jobId);
  }
  await adminClient.from('audit_logs').insert({
    actor_user_id: auth.actorId,
    action: isDeadLetter ? 'NOTIFICATION_DISPATCH_DEAD_LETTER' : 'NOTIFICATION_DISPATCH_FAILED',
    entity_table: 'background_jobs',
    entity_id: jobId ?? dedupKey,
    after_state: {
      channel: body.channel,
      provider: result.provider,
      recipient: maskRecipient(body.channel, body.to),
      retryable: result.retryable,
      error: result.error ?? 'dispatch_failed',
      dedup_key: dedupKey,
    },
  });

  return json(
    {
      dispatched: false,
      provider: result.provider,
      retryable: result.retryable,
      error: result.error ?? 'dispatch_failed',
      dedupKey,
    },
    result.retryable ? 502 : 422,
  );
}

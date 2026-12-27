// =============================================================================
// Core handler: payments-recovery-worker (Batch F4)
// Protected by CRON_SECRET (constant-time) OR authorised ops_admin/finance_manager JWT.
// 1. Calls expire_stale_payment_attempts(NULL) (F3 RPC).
// 2. Claims due signature-verified webhook events via claim_retryable_webhook_events().
// 3. Replays payment.captured through idempotent process_payment_capture(),
//    and completes each claim strictly with its active lease_token.
// =============================================================================
import { constantTimeEqual } from '../_shared/payment-gateway.ts';
import { corsHeaders, handleCorsOptions } from '../_shared/cors.ts';
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';

export interface RecoveryWorkerDeps {
  getEnv: EnvReader;
  createAdminClient: () => AdminClientLike;
  authenticateUser?: (authHeader: string) => Promise<{ id: string } | null>;
}

const ALLOWED_ROLES = ['super_admin', 'admin', 'ops_manager', 'finance_manager'];

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

interface ClaimedEvent {
  event_id: string;
  lease_token: string;
  gateway_name: string;
  gateway_event_id: string;
  event_type: string;
  payload_sanitized: {
    payload?: {
      payment?: {
        entity?: {
          id?: string;
          order_id?: string;
          amount?: number;
          currency?: string;
          method?: string;
          status?: string;
        };
      };
    };
  };
}

export async function handlePaymentsRecoveryWorker(
  req: Request,
  deps: RecoveryWorkerDeps,
): Promise<Response> {
  const preflight = handleCorsOptions(req);
  if (preflight) return preflight;
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: corsHeaders });
  }

  const cronSecret = deps.getEnv('CRON_SECRET')?.trim() ?? '';
  const providedCron = req.headers.get('x-cron-secret')?.trim() ?? '';
  const authHeader = req.headers.get('Authorization') ?? '';
  const bearerToken = authHeader.toLowerCase().startsWith('bearer ')
    ? authHeader.slice(7).trim()
    : '';

  let authorized = Boolean(
    cronSecret &&
      ((providedCron && constantTimeEqual(cronSecret, providedCron)) ||
        (bearerToken && constantTimeEqual(cronSecret, bearerToken))),
  );
  const adminClient = deps.createAdminClient();

  if (!authorized && authHeader && deps.authenticateUser) {
    const user = await deps.authenticateUser(authHeader);
    if (user) {
      const { data: roles } = await adminClient
        .from('user_roles')
        .select('role')
        .eq('user_id', user.id);
      authorized = (roles ?? []).some((r) => ALLOWED_ROLES.includes(String(r.role)));
    }
  }

  if (!authorized) {
    return json({ error: 'Unauthorized: CRON_SECRET or authorised admin/finance role required.' }, 401);
  }

  // 1. Expire stale initiated payment attempts (F3 idempotent RPC)
  const { data: expData, error: expErr } = await adminClient.rpc('expire_stale_payment_attempts', {
    p_order_id: null,
  });
  if (expErr) {
    return json({ error: `Stale expiry failed: ${expErr.message}` }, 500);
  }
  const expiredCount = Number((expData as { expired_count?: number } | null)?.expired_count ?? 0);

  // 2. Claim retryable signature-verified webhook events
  const { data: claimedData, error: claimErr } = await adminClient.rpc('claim_retryable_webhook_events', {
    p_limit: 20,
    p_lease_seconds: 120,
  });
  if (claimErr) {
    return json({ error: `Webhook claim failed: ${claimErr.message}` }, 500);
  }

  const claimed = (Array.isArray(claimedData) ? claimedData : []) as ClaimedEvent[];
  let processed = 0;
  let ignored = 0;
  let failed = 0;
  let deadLettered = 0;
  let staleLeases = 0;

  async function finalizeAttempt(
    ev: ClaimedEvent,
    outcome: 'processed' | 'ignored' | 'failed',
    errorMessage: string | null,
  ): Promise<void> {
    const { data: cRes, error: cErr } = await adminClient.rpc('complete_webhook_event_attempt', {
      p_event_id: ev.event_id,
      p_lease_token: ev.lease_token,
      p_outcome: outcome,
      p_error_message: errorMessage,
    });
    if (cErr) {
      failed++;
      return;
    }
    const payload = (cRes ?? {}) as { ok?: boolean; status?: string; reason?: string };
    if (payload.ok === false) {
      if (payload.reason === 'stale_or_invalid_lease') {
        staleLeases++;
      } else {
        failed++;
      }
      return;
    }
    if (outcome === 'failed') {
      if (payload.status === 'dead_letter') deadLettered++;
      else failed++;
      return;
    }
    if (outcome === 'ignored') {
      ignored++;
      return;
    }
    processed++;
  }

  for (const ev of claimed) {
    try {
      if (ev.event_type === 'payment.failed') {
        const entity = ev.payload_sanitized?.payload?.payment?.entity;
        if (entity?.order_id) {
          const client = adminClient as unknown as {
            from?: (t: string) => {
              update?: (row: Record<string, unknown>) => {
                eq: (c1: string, v1: unknown) => {
                  eq: (c2: string, v2: unknown) => {
                    in: (c3: string, v3: unknown[]) => Promise<{ error: { message: string } | null }>;
                  };
                };
              };
            };
          };
          if (typeof client.from === 'function') {
            const tbl = client.from('payments');
            if (tbl && typeof tbl.update === 'function') {
              const updRes = await tbl
                .update({
                  status: 'failed',
                  failed_at: new Date().toISOString(),
                  gateway_payment_id: entity.id ?? null,
                })
                .eq('gateway_name', ev.gateway_name)
                .eq('gateway_order_id', entity.order_id)
                .in('status', ['initiated', 'authorized']);
              if (updRes?.error) {
                await finalizeAttempt(ev, 'failed', updRes.error.message);
                continue;
              }
            }
          }
        }
        await finalizeAttempt(ev, 'processed', null);
        continue;
      }

      if (ev.event_type !== 'payment.captured') {
        await finalizeAttempt(ev, 'ignored', null);
        continue;
      }

      const entity = ev.payload_sanitized?.payload?.payment?.entity;
      if (
        !entity?.order_id ||
        !entity?.id ||
        typeof entity.amount !== 'number' ||
        !Number.isInteger(entity.amount) ||
        entity.amount <= 0
      ) {
        await finalizeAttempt(ev, 'failed', 'Missing or invalid sanitized payment payload fields');
        continue;
      }

      const { data: capData, error: capErr } = await adminClient.rpc('process_payment_capture', {
        p_gateway_name: ev.gateway_name,
        p_gateway_order_id: entity.order_id,
        p_gateway_payment_id: entity.id,
        p_amount_paise: entity.amount,
        p_currency: (entity.currency ?? 'INR').toUpperCase(),
        p_gateway_status: entity.status ?? 'captured',
        p_gateway_response: ev.payload_sanitized,
        p_payment_method: entity.method ?? null,
        p_actor_user_id: null,
      });

      const cap = (capData ?? {}) as { ok?: boolean; reason?: string };
      if (capErr || cap.ok === false) {
        await finalizeAttempt(ev, 'failed', capErr?.message ?? cap.reason ?? 'capture_failed');
        continue;
      }

      await finalizeAttempt(ev, 'processed', null);
    } catch (err) {
      await finalizeAttempt(ev, 'failed', (err as Error).message);
    }
  }

  return json(
    {
      ok: true,
      expiredPayments: expiredCount,
      claimedEvents: claimed.length,
      processed,
      ignored,
      failed,
      deadLettered,
      staleLeases,
    },
    200,
  );
}

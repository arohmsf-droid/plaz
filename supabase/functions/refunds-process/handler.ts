// =============================================================================
// Core handler: refunds-process
// Finance/Admin-only refund processor delegating atomically to
// `public.claim_and_record_refund()`. Zero direct writes to `refunds`,
// `payments`, `orders`, or `financial_ledger_entries`.
//
// NOTE on frozen 00025 RPC contract:
// `claim_and_record_refund()` currently requires `v_ref.status = 'approved'`
// (unless already `'completed'`, which returns idempotent=true). Therefore:
// - When queueing without gateway credentials, call with `p_complete: false`
//   (approved -> processing, HTTP 202).
// - When completing an approved refund with an external/confirmed gateway
//   refund ID, call with `p_complete: true` (approved -> completed + balanced
//   DR customer_refunds / CR gateway_clearing journal + payment/order state).
// - Completing an already-'processing' refund requires a future RPC adjustment
//   (documented as Milestone A1 blocker #1).
// =============================================================================
import type { AdminClientLike, EnvReader } from '../_shared/types.ts';

export const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const ALLOWED_ROLES = ['super_admin', 'admin', 'finance_manager'];

export interface RefundsProcessDeps {
  getEnv: EnvReader;
  createAdminClient: () => AdminClientLike;
  authenticateUser: (authHeader: string) => Promise<{ id: string } | null>;
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

export async function handleRefundsProcess(
  req: Request,
  deps: RefundsProcessDeps,
): Promise<Response> {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405, headers: corsHeaders });

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return json({ error: 'Unauthorized' }, 401);

  const user = await deps.authenticateUser(authHeader);
  if (!user) return json({ error: 'Unauthorized' }, 401);

  const adminClient = deps.createAdminClient();
  const { data: roles, error: roleErr } = await adminClient
    .from('user_roles')
    .select('role')
    .eq('user_id', user.id);

  if (roleErr) return json({ error: 'Role verification failed' }, 500);

  const authorized = (roles ?? []).some((r) => ALLOWED_ROLES.includes(String(r.role)));
  if (!authorized) return json({ error: 'Forbidden' }, 403);

  let body: { refundId?: string; gatewayRefundId?: string; complete?: boolean };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  const refundId = body.refundId?.trim();
  if (!refundId) return json({ error: 'refundId required' }, 400);

  const gatewayConfigured = Boolean(deps.getEnv('PAYMENT_GATEWAY_KEY_SECRET'));
  const gatewayRefundId = body.gatewayRefundId?.trim() || null;

  // Complete only when caller confirms completion with a gatewayRefundId and gateway is configured.
  const shouldComplete = Boolean(body.complete && gatewayRefundId && gatewayConfigured);

  const { data, error } = await adminClient.rpc('claim_and_record_refund', {
    p_refund_id: refundId,
    p_gateway_refund_id: gatewayRefundId,
    p_complete: shouldComplete,
    p_actor_user_id: user.id,
  });

  if (error) {
    const isBusinessError = /only approved refunds|not refundable|exceeds remaining refundable/i.test(
      error.message,
    );
    return json({ error: error.message }, isBusinessError ? 409 : 500);
  }

  const res = (data ?? {}) as {
    ok?: boolean;
    idempotent?: boolean;
    refund_id?: string;
    status?: string;
    reason?: string;
  };

  if (res.ok === false) {
    if (res.reason === 'refund_not_found') return json({ error: 'Refund not found' }, 404);
    return json({ error: res.reason ?? 'Refund could not be processed' }, 409);
  }

  if (res.idempotent) {
    return json({ idempotent: true, refundId, status: res.status ?? 'completed' }, 200);
  }

  if (!shouldComplete) {
    return json(
      {
        refundId: res.refund_id ?? refundId,
        status: res.status ?? 'processing',
        note: gatewayConfigured
          ? 'Refund claimed as processing; awaiting confirmed gatewayRefundId to complete.'
          : 'Payment gateway credentials not configured; refund queued for manual/API execution.',
      },
      202,
    );
  }

  return json(
    {
      refundId: res.refund_id ?? refundId,
      status: res.status ?? 'completed',
      gatewayRefundId,
    },
    200,
  );
}

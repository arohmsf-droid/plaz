// =============================================================================
// Core handler: settlements-generate
// Finance/Admin-only settlement generator delegating atomically to
// `public.generate_seller_settlement()`. Populates `settlement_items`,
// deducts completed refunds, holds negative net payouts (`status = 'on_hold'`),
// and preserves maker-checker controls. Zero direct table inserts.
// =============================================================================
import { corsHeaders, handleCorsOptions } from '../_shared/cors.ts';
import type { AdminClientLike } from '../_shared/types.ts';

const ALLOWED_ROLES = ['super_admin', 'admin', 'finance_manager'];
const ISO_DATE_RX = /^\d{4}-\d{2}-\d{2}$/;

export interface SettlementsGenerateDeps {
  createAdminClient: () => AdminClientLike;
  authenticateUser: (authHeader: string) => Promise<{ id: string } | null>;
}

function json(body: Record<string, unknown>, status: number): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
}

export async function handleSettlementsGenerate(
  req: Request,
  deps: SettlementsGenerateDeps,
): Promise<Response> {
  const preflight = handleCorsOptions(req);
  if (preflight) return preflight;
  if (req.method !== 'POST') {
    return new Response('Method Not Allowed', { status: 405, headers: corsHeaders });
  }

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

  const allowed = (roles ?? []).some((r) => ALLOWED_ROLES.includes(String(r.role)));
  if (!allowed) return json({ error: 'Forbidden' }, 403);

  let body: {
    sellerId?: string;
    periodStart?: string;
    periodEnd?: string;
    adjustmentsInr?: number;
    extraRefundsInr?: number;
    notes?: string;
  };
  try {
    body = await req.json();
  } catch {
    return json({ error: 'Malformed JSON payload' }, 400);
  }

  const sellerId = body.sellerId?.trim();
  const periodStart = body.periodStart?.trim();
  const periodEnd = body.periodEnd?.trim();
  if (!sellerId || !periodStart || !periodEnd) {
    return json({ error: 'sellerId, periodStart, and periodEnd are required' }, 400);
  }
  if (!ISO_DATE_RX.test(periodStart) || !ISO_DATE_RX.test(periodEnd)) {
    return json({ error: 'periodStart and periodEnd must be YYYY-MM-DD' }, 400);
  }
  if (periodEnd < periodStart) {
    return json({ error: 'period_end must be on or after period_start.' }, 400);
  }

  const adjustmentsInr = body.adjustmentsInr ?? 0;
  const extraRefundsInr = body.extraRefundsInr ?? 0;
  if (typeof adjustmentsInr !== 'number' || !Number.isFinite(adjustmentsInr)) {
    return json({ error: 'adjustmentsInr must be a finite number' }, 400);
  }
  if (typeof extraRefundsInr !== 'number' || !Number.isFinite(extraRefundsInr) || extraRefundsInr < 0) {
    return json({ error: 'extraRefundsInr must be a non-negative number' }, 400);
  }

  const { data, error } = await adminClient.rpc('generate_seller_settlement', {
    p_seller_id: sellerId,
    p_period_start: periodStart,
    p_period_end: periodEnd,
    p_actor_user_id: user.id,
    p_adjustments_inr: adjustmentsInr,
    p_extra_refunds_inr: extraRefundsInr,
    p_notes: body.notes ?? null,
  });

  if (error) {
    const isClientError = /period_end must be|cannot be negative|duplicate key|unique constraint/i.test(
      error.message,
    );
    return json({ error: error.message }, isClientError ? 409 : 500);
  }

  const settlement = (data ?? {}) as Record<string, unknown>;
  return json(
    {
      settlement,
      lineItemsCount: Number(settlement.items_included ?? 0),
    },
    201,
  );
}

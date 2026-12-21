// =============================================================================
// Shared Auth Helper for Internal / Cron Edge Functions
// Accepts either constant-time CRON_SECRET bearer token OR verified admin JWT.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

function timingSafeEqual(a: string, b: string): boolean {
  if (a.length !== b.length) return false;
  let diff = 0;
  for (let i = 0; i < a.length; i++) {
    diff |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return diff === 0;
}

export async function authorizeCronOrAdmin(
  req: Request,
  allowedRoles: string[] = ['super_admin', 'admin'],
): Promise<{ authorized: boolean; mode: 'cron' | 'admin' | null; actorId: string | null }> {
  const authHeader = req.headers.get('Authorization') ?? '';
  const cronSecret = Deno.env.get('CRON_SECRET');

  if (cronSecret && authHeader.startsWith('Bearer ')) {
    const token = authHeader.slice(7).trim();
    if (token && timingSafeEqual(token, cronSecret)) {
      return { authorized: true, mode: 'cron', actorId: null };
    }
  }

  if (!authHeader.startsWith('Bearer ')) {
    return { authorized: false, mode: null, actorId: null };
  }

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  if (!supabaseUrl || !anonKey || !serviceKey) {
    return { authorized: false, mode: null, actorId: null };
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return { authorized: false, mode: null, actorId: null };

  const adminClient = createClient(supabaseUrl, serviceKey);
  const { data: roles } = await adminClient
    .from('user_roles')
    .select('role')
    .eq('user_id', user.id);

  const ok = (roles ?? []).some((r) => allowedRoles.includes(r.role));
  return ok
    ? { authorized: true, mode: 'admin', actorId: user.id }
    : { authorized: false, mode: null, actorId: null };
}

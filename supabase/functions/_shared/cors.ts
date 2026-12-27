// =============================================================================
// Shared CORS & Origin Allowlist helper for Supabase Edge Functions (F12.46C4).
// Reads comma-separated ALLOWED_ORIGINS env var when configured; otherwise
// defaults to '*' for local dev compatibility.
// =============================================================================
export const corsHeaders: Record<string, string> = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type, x-cron-secret',
  'Access-Control-Allow-Methods': 'POST, OPTIONS',
};

export const CORS_HEADERS: Record<string, string> = corsHeaders;

export function getCorsHeaders(req: Request, allowedOriginsEnv?: string): Record<string, string> {
  const rawList = allowedOriginsEnv ?? (typeof Deno !== 'undefined' ? Deno.env.get('ALLOWED_ORIGINS') : undefined) ?? '';
  const allowlist = rawList
    .split(',')
    .map((o) => o.trim())
    .filter(Boolean);
  if (allowlist.length === 0) {
    return corsHeaders;
  }
  const reqOrigin = req.headers.get('origin') ?? '';
  const matched = allowlist.includes(reqOrigin) ? reqOrigin : allowlist[0] ?? 'null';
  return {
    ...corsHeaders,
    'Access-Control-Allow-Origin': matched,
    Vary: 'Origin',
  };
}

export function jsonResponse(body: Record<string, unknown>, status: number, req?: Request): Response {
  const headers = req ? getCorsHeaders(req) : corsHeaders;
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...headers, 'Content-Type': 'application/json' },
  });
}

export function handleCorsOptions(req: Request): Response | null {
  if (req.method === 'OPTIONS') {
    return new Response('ok', { status: 200, headers: getCorsHeaders(req) });
  }
  return null;
}

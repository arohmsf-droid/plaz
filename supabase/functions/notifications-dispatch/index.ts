// =============================================================================
// Supabase Edge Function: notifications-dispatch
// Protected: requires CRON_SECRET or verified admin/ops/support JWT.
// Reads provider API keys from server-only secrets only.
// =============================================================================
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const auth = await authorizeCronOrAdmin(req, [
    'super_admin',
    'admin',
    'ops_manager',
    'support_agent',
  ]);
  if (!auth.authorized) {
    return new Response(JSON.stringify({ error: 'Unauthorized: CRON_SECRET or authorized staff role required.' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const body = (await req.json()) as {
    channel: 'email' | 'sms' | 'push';
    to: string;
    subject?: string;
    message: string;
  };

  if (body.channel === 'email' && !Deno.env.get('EMAIL_PROVIDER_API_KEY')) {
    return new Response(JSON.stringify({ dispatched: false, reason: 'EMAIL_PROVIDER_API_KEY not configured' }), {
      status: 202,
      headers: { 'Content-Type': 'application/json' },
    });
  }
  if (body.channel === 'sms' && !Deno.env.get('SMS_OTP_PROVIDER_API_KEY')) {
    return new Response(JSON.stringify({ dispatched: false, reason: 'SMS_OTP_PROVIDER_API_KEY not configured' }), {
      status: 202,
      headers: { 'Content-Type': 'application/json' },
    });
  }
  if (body.channel === 'push' && !Deno.env.get('PUSH_NOTIFICATION_SERVER_KEY')) {
    return new Response(JSON.stringify({ dispatched: false, reason: 'PUSH_NOTIFICATION_SERVER_KEY not configured' }), {
      status: 202,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  return new Response(
    JSON.stringify({ dispatched: false, reason: `Adapter pending vendor selection for ${body.channel}` }),
    { status: 202, headers: { 'Content-Type': 'application/json' } },
  );
});

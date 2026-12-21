// =============================================================================
// Supabase Edge Function: notifications-dispatch
// Provider-agnostic dispatcher for Email / SMS / Push notifications.
// Reads API keys from server-only secrets; safely reports unconfigured providers.
// =============================================================================
Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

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

  // Provider adapter hook goes here once founder selects email/SMS/push vendor.
  return new Response(
    JSON.stringify({ dispatched: false, reason: `Adapter pending vendor selection for ${body.channel}` }),
    { status: 202, headers: { 'Content-Type': 'application/json' } },
  );
});

// =============================================================================
// Supabase Edge Function: verification-expiry-alerts
// Protected: requires CRON_SECRET or verified admin/inspector JWT.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

Deno.serve(async (req) => {
  if (req.method !== 'POST') return new Response('Method Not Allowed', { status: 405 });

  const auth = await authorizeCronOrAdmin(req, [
    'super_admin',
    'admin',
    'quality_inspector',
    'verification_reviewer',
  ]);
  if (!auth.authorized) {
    return new Response(JSON.stringify({ error: 'Unauthorized: CRON_SECRET or reviewer role required.' }), {
      status: 401,
      headers: { 'Content-Type': 'application/json' },
    });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const horizon = new Date();
  horizon.setDate(horizon.getDate() + 30);
  const horizonDate = horizon.toISOString().slice(0, 10);

  const [{ data: docs }, { data: labs }, { data: badges }] = await Promise.all([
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

  const notifications: Array<{
    user_id: string;
    channel: string;
    title: string;
    body: string;
    data_json: Record<string, unknown>;
  }> = [];

  for (const doc of docs ?? []) {
    const s = (doc as { sellers: { user_id: string; business_name: string } }).sellers;
    notifications.push({
      user_id: s.user_id,
      channel: 'in_app',
      title: 'Compliance document expiring soon',
      body: `${doc.document_type} for ${s.business_name} expires on ${doc.expires_at}. Please upload a renewed document.`,
      data_json: { entity: 'seller_document', id: doc.id, expires_at: doc.expires_at },
    });
  }

  for (const lab of labs ?? []) {
    const s = (lab as { sellers: { user_id: string; business_name: string } }).sellers;
    notifications.push({
      user_id: s.user_id,
      channel: 'in_app',
      title: 'Lab report expiring soon',
      body: `Lab report #${lab.report_number} for ${s.business_name} expires on ${lab.expires_at}.`,
      data_json: { entity: 'lab_report', id: lab.id, expires_at: lab.expires_at },
    });
  }

  for (const badge of badges ?? []) {
    const s = (badge as { sellers: { user_id: string; business_name: string } }).sellers;
    const b = (badge as { verification_badges: { name: string } }).verification_badges;
    notifications.push({
      user_id: s.user_id,
      channel: 'in_app',
      title: 'Verification badge nearing expiry',
      body: `Badge "${b.name}" for ${s.business_name} expires on ${badge.expires_at}.`,
      data_json: { entity: 'awarded_verification_badge', id: badge.id, expires_at: badge.expires_at },
    });
  }

  if (notifications.length > 0) {
    await adminClient.from('notifications').insert(notifications);
  }

  return new Response(
    JSON.stringify({
      created: notifications.length,
      docs: (docs ?? []).length,
      labs: (labs ?? []).length,
      badges: (badges ?? []).length,
    }),
    { status: 200, headers: { 'Content-Type': 'application/json' } },
  );
});

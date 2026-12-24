// =============================================================================
// Supabase Edge Function: media-signed-url
// Issues short-lived signed URLs ONLY after DB-level ownership/role checks,
// scan_status='clean' check, legal restriction check, and live source
// revalidation for customer disclosures. Logs mandatory audit entries!
//
// NOTE: Revocation stops NEW signed URL generation immediately. Already-issued
// signed URLs remain usable ONLY until their short TTL expires (2-5 minutes).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const adminClient = createClient(supabaseUrl, serviceKey);

  const { targetType, targetId, download } = (await req.json()) as {
    targetType?:
      | 'seller_document'
      | 'partner_document'
      | 'lab_report'
      | 'seller_media'
      | 'order_evidence'
      | 'customer_disclosure'
      | 'product_staging';
    targetId?: string;
    download?: boolean;
  };
  if (!targetType || !targetId) {
    return new Response(JSON.stringify({ error: 'targetType and targetId are required.' }), {
      status: 400,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  }

  // Customer disclosures are publicly viewable ONLY when live source + disclosure checks pass!
  if (targetType === 'customer_disclosure') {
    const { data: check, error: chkErr } = await adminClient.rpc('check_disclosure_deliverability', {
      p_disclosure_id: targetId,
    });
    if (chkErr || !check?.deliverable) {
      return new Response(JSON.stringify({ error: 'Disclosure is not currently available.', reason: check?.reason }), {
        status: 403,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }
    const ttl = 300; // 5 min
    const { data: signed, error: signErr } = await adminClient.storage
      .from(check.bucket)
      .createSignedUrl(check.path, ttl, { download: Boolean(download) });
    if (signErr || !signed) {
      return new Response(JSON.stringify({ error: signErr?.message ?? 'Failed to sign URL' }), {
        status: 500,
        headers: { ...corsHeaders, 'Content-Type': 'application/json' },
      });
    }
    return new Response(
      JSON.stringify({
        signedUrl: signed.signedUrl,
        expiresInSeconds: ttl,
        displayStatus: check.display_status,
        isExpiredOrHistorical: check.is_expired_or_historical,
      }),
      { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }

  // All non-disclosure targets require authenticated caller!
  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  const { data: rolesRows } = await adminClient.from('user_roles').select('role').eq('user_id', user.id);
  const roles = new Set((rolesRows ?? []).map((r) => r.role));
  const { data: sellerRow } = await adminClient.from('sellers').select('id').eq('user_id', user.id).maybeSingle();
  const sellerId = sellerRow?.id ?? null;

  let bucket = '';
  let path = '';
  let ttl = 300;
  let entityTable = '';

  if (targetType === 'seller_document') {
    entityTable = 'seller_documents';
    const { data: doc } = await adminClient.from('seller_documents').select('*').eq('id', targetId).maybeSingle();
    if (!doc) return new Response(JSON.stringify({ error: 'Document not found' }), { status: 404, headers: corsHeaders });
    if (doc.scan_status !== 'clean' || doc.legal_restriction_status !== 'none' || doc.storage_object_erased_at) {
      return new Response(JSON.stringify({ error: 'Document unavailable (scan/quarantine/legal restriction).' }), { status: 403, headers: corsHeaders });
    }
    const isIdentity = doc.document_scope === 'identity';
    const authorized =
      doc.seller_id === sellerId ||
      roles.has('super_admin') ||
      roles.has('admin') ||
      (isIdentity ? roles.has('finance_manager') : roles.has('quality_inspector') || roles.has('verification_reviewer'));
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = doc.bucket_name;
    path = doc.storage_path;
    ttl = isIdentity ? 120 : 300; // 2 min for PAN/ID/bank!
  } else if (targetType === 'partner_document') {
    entityTable = 'partner_documents';
    const { data: pdoc } = await adminClient.from('partner_documents').select('*').eq('id', targetId).maybeSingle();
    if (!pdoc) return new Response(JSON.stringify({ error: 'Partner document not found' }), { status: 404, headers: corsHeaders });
    if (pdoc.scan_status !== 'clean') {
      return new Response(JSON.stringify({ error: 'Partner document unavailable (pending/failed/quarantined scan).' }), { status: 403, headers: corsHeaders });
    }
    const { data: dpRow } = await adminClient.from('delivery_partners').select('id').eq('user_id', user.id).maybeSingle();
    const isIdentity = pdoc.document_scope === 'identity';
    const authorized =
      Boolean(dpRow?.id && pdoc.partner_id === dpRow.id) ||
      roles.has('super_admin') ||
      roles.has('admin') ||
      roles.has('ops_manager') ||
      roles.has('verification_reviewer');
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = pdoc.bucket_name;
    path = pdoc.storage_path;
    ttl = isIdentity ? 120 : 300;
  } else if (targetType === 'lab_report') {
    entityTable = 'lab_reports';
    const { data: lab } = await adminClient.from('lab_reports').select('*').eq('id', targetId).maybeSingle();
    if (!lab) return new Response(JSON.stringify({ error: 'Lab report not found' }), { status: 404, headers: corsHeaders });
    if (lab.scan_status !== 'clean' || lab.legal_restriction_status !== 'none' || lab.storage_object_erased_at) {
      return new Response(JSON.stringify({ error: 'Lab report unavailable.' }), { status: 403, headers: corsHeaders });
    }
    const authorized =
      lab.seller_id === sellerId || roles.has('super_admin') || roles.has('admin') || roles.has('quality_inspector') || roles.has('verification_reviewer');
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = lab.bucket_name;
    path = lab.storage_path;
  } else if (targetType === 'seller_media') {
    entityTable = 'seller_media';
    const { data: m } = await adminClient.from('seller_media').select('*').eq('id', targetId).maybeSingle();
    if (!m || m.scan_status !== 'clean' || m.legal_restriction_status !== 'none' || m.storage_object_erased_at) {
      return new Response(JSON.stringify({ error: 'Media unavailable.' }), { status: 403, headers: corsHeaders });
    }
    const authorized = m.seller_id === sellerId || roles.has('super_admin') || roles.has('admin') || roles.has('quality_inspector') || roles.has('verification_reviewer');
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = m.bucket_name;
    path = m.storage_path;
  } else if (targetType === 'order_evidence') {
    entityTable = 'order_evidence';
    const { data: ev } = await adminClient.from('order_evidence').select('*').eq('id', targetId).maybeSingle();
    if (!ev || ev.scan_status !== 'clean') {
      return new Response(JSON.stringify({ error: 'Evidence unavailable (pending scan or quarantined).' }), { status: 403, headers: corsHeaders });
    }
    let authorized =
      ev.uploaded_by === user.id ||
      roles.has('super_admin') ||
      roles.has('admin') ||
      roles.has('ops_manager') ||
      roles.has('hub_manager') ||
      roles.has('support_agent') ||
      roles.has('finance_manager') ||
      roles.has('quality_inspector');
    if (!authorized && sellerId) {
      const { data: sellerOrder } = await adminClient
        .from('order_items')
        .select('id')
        .eq('order_id', ev.order_id)
        .eq('seller_id', sellerId)
        .limit(1)
        .maybeSingle();
      if (sellerOrder) authorized = true;
    }
    if (!authorized && ev.customer_visible === true) {
      const { data: custRow } = await adminClient.from('customers').select('id').eq('user_id', user.id).maybeSingle();
      if (custRow) {
        const { data: ownOrder } = await adminClient
          .from('orders')
          .select('id')
          .eq('id', ev.order_id)
          .eq('customer_id', custRow.id)
          .maybeSingle();
        if (ownOrder) authorized = true;
      }
    }
    if (!authorized && ev.assignment_id) {
      const { data: partnerRow } = await adminClient.from('delivery_partners').select('id').eq('user_id', user.id).maybeSingle();
      if (partnerRow) {
        const { data: assignRow } = await adminClient
          .from('delivery_assignments')
          .select('id')
          .eq('id', ev.assignment_id)
          .eq('delivery_partner_id', partnerRow.id)
          .maybeSingle();
        if (assignRow) authorized = true;
      }
    }
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = ev.bucket_name;
    path = ev.storage_path;
  } else if (targetType === 'product_staging') {
    entityTable = 'product_images';
    const { data: img } = await adminClient.from('product_images').select('*, products!inner(seller_id)').eq('id', targetId).maybeSingle();
    const ownerId = (img as { products?: { seller_id?: string } } | null)?.products?.seller_id;
    if (!img || img.scan_status !== 'clean' || !img.staging_path) {
      return new Response(JSON.stringify({ error: 'Staging image unavailable.' }), { status: 403, headers: corsHeaders });
    }
    const authorized = ownerId === sellerId || roles.has('super_admin') || roles.has('admin') || roles.has('quality_inspector') || roles.has('verification_reviewer');
    if (!authorized) return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
    bucket = img.staging_bucket;
    path = img.staging_path;
  }

  const { data: signed, error: signErr } = await adminClient.storage
    .from(bucket)
    .createSignedUrl(path, ttl, { download: Boolean(download) });
  if (signErr || !signed) {
    return new Response(JSON.stringify({ error: signErr?.message ?? 'Signing failed.' }), { status: 500, headers: corsHeaders });
  }

  // Mandatory audit log on every sensitive read!
  await adminClient.from('audit_logs').insert({
    actor_user_id: user.id,
    action: 'SENSITIVE_MEDIA_SIGNED_URL_ISSUED',
    entity_table: entityTable,
    entity_id: targetId,
    after_state: { bucket, ttl, download: Boolean(download) },
  });

  return new Response(
    JSON.stringify({ signedUrl: signed.signedUrl, expiresInSeconds: ttl }),
    { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
  );
});

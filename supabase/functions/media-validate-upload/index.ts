// =============================================================================
// Supabase Edge Function: media-validate-upload
// Validates magic bytes (rejects spoofed MIME & video), computes SHA-256,
// runs fail-closed malware scan via ClamAV adapter, updates matching DB row,
// queues retries on scanner outage, and writes audit_logs.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { createMalwareScanner, detectMagicMime } from '../_shared/malware-scanner.ts';
import { persistMediaScanResult } from './persist.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

const MAX_BYTES_BY_BUCKET: Record<string, number> = {
  'product-media-staging': 3 * 1024 * 1024, // Aligned with migration 00021 chk_product_images_size_3mb
  'seller-media': 5 * 1024 * 1024,
  'verification-documents': 15 * 1024 * 1024,
  'identity-documents': 10 * 1024 * 1024,
  'order-evidence': 8 * 1024 * 1024,
};

async function sha256Hex(bytes: Uint8Array): Promise<string> {
  const hash = await crypto.subtle.digest('SHA-256', new Uint8Array(bytes));
  return Array.from(new Uint8Array(hash))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const authHeader = req.headers.get('Authorization');
  if (!authHeader) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const userClient = createClient(supabaseUrl, Deno.env.get('SUPABASE_ANON_KEY') ?? '', {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: { user } } = await userClient.auth.getUser();
  if (!user) return new Response(JSON.stringify({ error: 'Unauthorized' }), { status: 401, headers: corsHeaders });

  let body: { bucket?: string; path?: string; expectedMime?: string };
  try {
    body = (await req.json()) as { bucket?: string; path?: string; expectedMime?: string };
  } catch {
    return new Response(JSON.stringify({ error: 'Invalid JSON request body.' }), { status: 400, headers: corsHeaders });
  }
  const { bucket, path, expectedMime } = body;
  const safePathRegex =
    /^[0-9a-fA-F-]+\/(?:[a-z0-9_]+\/)*[0-9a-fA-F-]+\.(jpg|jpeg|png|webp|pdf)$/;
  if (
    !bucket ||
    !path ||
    !MAX_BYTES_BY_BUCKET[bucket] ||
    path.includes('..') ||
    path.includes('\\') ||
    path.startsWith('/') ||
    !safePathRegex.test(path)
  ) {
    return new Response(JSON.stringify({ error: 'Invalid bucket or path.' }), { status: 400, headers: corsHeaders });
  }

  const adminClient = createClient(supabaseUrl, Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '');

  // Authorize caller for this exact bucket & object path BEFORE downloading, scanning, or deleting!
  const { data: roleRows } = await adminClient.from('user_roles').select('role').eq('user_id', user.id);
  const roles = new Set((roleRows ?? []).map((r) => r.role));
  const { data: sellerRow } = await adminClient.from('sellers').select('id').eq('user_id', user.id).maybeSingle();
  const sellerId = sellerRow?.id ?? null;
  const parts = path.split('/');
  const firstSegment = parts[0];
  let authorized = roles.has('super_admin') || roles.has('admin');

  if (!authorized) {
    if (bucket === 'product-media-staging' || bucket === 'seller-media' || bucket === 'identity-documents') {
      authorized = Boolean(sellerId && firstSegment === sellerId);
    } else if (bucket === 'verification-documents') {
      if (parts[1] === 'originals' && parts[2] === 'seller_docs') {
        authorized = Boolean(sellerId && firstSegment === sellerId);
      } else if (parts[1] === 'originals' && parts[2] === 'partner_docs') {
        const { data: partnerRow } = await adminClient.from('delivery_partners').select('id').eq('user_id', user.id).maybeSingle();
        authorized = Boolean(partnerRow?.id && firstSegment === partnerRow.id);
      } else if (parts[1] === 'originals' && parts[2] === 'inspections') {
        authorized = roles.has('quality_inspector');
      } else if (parts[1] === 'disclosures') {
        authorized = roles.has('verification_reviewer');
      }
    } else if (bucket === 'order-evidence') {
      const stage = parts[1];
      if (roles.has('ops_manager') || roles.has('hub_manager')) {
        authorized = true;
      } else if (roles.has('support_agent') && ['complaint', 'return_refund', 'damage'].includes(stage)) {
        authorized = true;
      } else {
        if (sellerId && ['packing', 'dispatch', 'damage'].includes(stage)) {
          const { data: sellerOrder } = await adminClient
            .from('order_items')
            .select('id')
            .eq('order_id', firstSegment)
            .eq('seller_id', sellerId)
            .limit(1)
            .maybeSingle();
          if (sellerOrder) authorized = true;
        }
        if (!authorized && ['complaint', 'return_refund', 'damage'].includes(stage)) {
          const { data: customerRow } = await adminClient.from('customers').select('id').eq('user_id', user.id).maybeSingle();
          if (customerRow) {
            const { data: ownOrder } = await adminClient
              .from('orders')
              .select('id')
              .eq('id', firstSegment)
              .eq('customer_id', customerRow.id)
              .maybeSingle();
            if (ownOrder) authorized = true;
          }
        }
        if (!authorized && ['hub_receiving', 'delivery_pod', 'damage'].includes(stage)) {
          const { data: partnerRow } = await adminClient.from('delivery_partners').select('id').eq('user_id', user.id).maybeSingle();
          if (partnerRow) {
            const { data: shipRows } = await adminClient
              .from('logistics_shipments')
              .select('id')
              .eq('order_id', firstSegment);
            const shipIds = (shipRows ?? []).map((s) => s.id);
            if (shipIds.length > 0) {
              const { data: assignRow } = await adminClient
                .from('delivery_assignments')
                .select('id')
                .in('shipment_id', shipIds)
                .eq('delivery_partner_id', partnerRow.id)
                .limit(1)
                .maybeSingle();
              if (assignRow) authorized = true;
            }
          }
        }
      }
    }
  }

  if (!authorized) {
    return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
  }

  const { data: blob, error: dlErr } = await adminClient.storage.from(bucket).download(path);
  if (dlErr || !blob) {
    return new Response(JSON.stringify({ error: 'Uploaded object not found.' }), { status: 404, headers: corsHeaders });
  }

  const bytes = new Uint8Array(await blob.arrayBuffer());
  const maxBytes = MAX_BYTES_BY_BUCKET[bucket];
  const detectedMime = detectMagicMime(bytes);
  const pdfAllowed = ['verification-documents', 'identity-documents', 'order-evidence'].includes(bucket);

  const rejectInvalid = async (reason: string) => {
    await adminClient.storage.from(bucket).remove([path]);
    await adminClient.from('audit_logs').insert({
      actor_user_id: user.id,
      action: 'MEDIA_REJECTED_AND_REMOVED',
      entity_table: 'storage.objects',
      entity_id: `${bucket}/${path}`,
      after_state: { reason, detectedMime, expectedMime, size: bytes.length },
    });
    return new Response(JSON.stringify({ scanStatus: 'quarantined', rejected: true, reason }), {
      status: 422,
      headers: { ...corsHeaders, 'Content-Type': 'application/json' },
    });
  };

  if (bytes.length > maxBytes) return await rejectInvalid('File exceeds bucket size limit.');
  if (!detectedMime) return await rejectInvalid('Unsupported file signature (only JPEG/PNG/WebP/PDF allowed; no video).');
  if (detectedMime === 'application/pdf' && !pdfAllowed) return await rejectInvalid('PDF not permitted in image-only bucket.');
  if (expectedMime && expectedMime !== detectedMime) return await rejectInvalid('Declared MIME type does not match magic bytes.');

  const checksum = await sha256Hex(bytes);
  const scanner = createMalwareScanner();

  let scanStatus: 'clean' | 'quarantined' | 'scan_failed' = 'scan_failed';
  let scanMeta: Record<string, unknown> = { reason: 'scanner_unconfigured_fail_closed' };

  if (scanner) {
    const res = await scanner.scan(bytes, detectedMime);
    scanStatus = res.status;
    scanMeta = { engine: res.engine, signature: res.signature, error: res.error, latencyMs: res.latencyMs };
  }

  // Queue deduplicated retry job for ANY fail-closed scan_failed outcome (unconfigured or transient outage).
  if (scanStatus === 'scan_failed') {
    const { error: jobErr } = await adminClient.from('background_jobs').insert({
      job_type: 'media_rescan',
      dedup_key: `${bucket}:${path}:${checksum}`,
      max_attempts: 5,
      payload_json: { bucket, path, expectedMime: detectedMime, checksum },
    });
    if (jobErr && jobErr.code !== '23505') {
      scanMeta = { ...scanMeta, rescanQueueError: jobErr.message };
    }
  }

  // Persist scan status & checksum across matching metadata table (never ignore DB errors!)
  const patch = { scan_status: scanStatus, sha256_checksum: checksum };
  const persistRes = await persistMediaScanResult(adminClient, bucket, path, patch);

  const { error: auditErr } = await adminClient.from('audit_logs').insert({
    actor_user_id: user.id,
    action: persistRes.ok ? 'MEDIA_SCAN_COMPLETED' : 'MEDIA_SCAN_PERSIST_FAILED',
    entity_table: 'storage.objects',
    entity_id: `${bucket}/${path}`,
    after_state: {
      scanStatus,
      checksum,
      detectedMime,
      persisted: persistRes.ok,
      failedTable: persistRes.failedTable,
      persistErrorCode: persistRes.errorCode,
      ...scanMeta,
    },
  });
  if (auditErr) {
    console.error('media-validate-upload audit_logs insert failed', { code: auditErr.code });
  }

  if (!persistRes.ok) {
    console.error('media-validate-upload metadata update failed', {
      table: persistRes.failedTable,
      code: persistRes.errorCode,
    });
    return new Response(
      JSON.stringify({
        ok: false,
        persisted: false,
        scanStatus: 'scan_failed',
        error: 'Failed to persist malware scan status.',
        failedTable: persistRes.failedTable,
        errorCode: persistRes.errorCode,
      }),
      { status: 500, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
    );
  }

  return new Response(
    JSON.stringify({ scanStatus, checksum, detectedMime, persisted: true, ...scanMeta }),
    { status: 200, headers: { ...corsHeaders, 'Content-Type': 'application/json' } },
  );
});

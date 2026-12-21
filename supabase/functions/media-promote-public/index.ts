// =============================================================================
// Supabase Edge Function: media-promote-public
// Server-only promotion from private `product-media-staging` -> public
// `product-images` bucket after scan_status='clean' AND reviewer approval.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';

const corsHeaders = {
  'Access-Control-Allow-Origin': '*',
  'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type',
};

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: corsHeaders });

  const auth = await authorizeCronOrAdmin(req, ['super_admin', 'admin', 'verification_reviewer']);
  if (!auth.authorized || !auth.actorId) {
    return new Response(JSON.stringify({ error: 'Forbidden' }), { status: 403, headers: corsHeaders });
  }

  const { productImageId } = (await req.json()) as { productImageId?: string };
  if (!productImageId) {
    return new Response(JSON.stringify({ error: 'productImageId is required.' }), { status: 400, headers: corsHeaders });
  }

  const adminClient = createClient(
    Deno.env.get('SUPABASE_URL') ?? '',
    Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
  );

  const { data: img } = await adminClient.from('product_images').select('*').eq('id', productImageId).single();
  if (!img || !img.staging_path) {
    return new Response(JSON.stringify({ error: 'Staging image not found.' }), { status: 404, headers: corsHeaders });
  }
  if (img.scan_status !== 'clean') {
    return new Response(JSON.stringify({ error: 'Image must pass malware scan (clean) before publication.' }), { status: 409, headers: corsHeaders });
  }
  if (img.review_status === 'rejected' || img.review_status === 'revoked' || img.archived_at) {
    return new Response(JSON.stringify({ error: 'Rejected, revoked, or archived images cannot be promoted publicly.' }), { status: 409, headers: corsHeaders });
  }

  const { data: fileBlob, error: dlErr } = await adminClient.storage
    .from(img.staging_bucket)
    .download(img.staging_path);
  if (dlErr || !fileBlob) {
    return new Response(JSON.stringify({ error: 'Unable to read staging object.' }), { status: 404, headers: corsHeaders });
  }

  const ext = img.staging_path.split('.').pop() || 'webp';
  const pubPath = `${img.product_id}/${img.id}.${ext}`;
  const { error: upErr } = await adminClient.storage
    .from('product-images')
    .upload(pubPath, fileBlob, { contentType: img.mime_type || 'image/webp', upsert: false });

  if (upErr && !upErr.message.includes('already exists')) {
    return new Response(JSON.stringify({ error: upErr.message }), { status: 500, headers: corsHeaders });
  }

  await adminClient
    .from('product_images')
    .update({
      review_status: 'approved',
      published_bucket: 'product-images',
      published_path: pubPath,
      reviewed_by: auth.actorId,
      reviewed_at: new Date().toISOString(),
      published_at: new Date().toISOString(),
    })
    .eq('id', img.id);

  await adminClient.from('audit_logs').insert({
    actor_user_id: auth.actorId,
    action: 'PRODUCT_IMAGE_PROMOTED_PUBLIC',
    entity_table: 'product_images',
    entity_id: img.id,
    after_state: { published_bucket: 'product-images', published_path: pubPath },
  });

  return new Response(JSON.stringify({ promoted: true, publishedPath: pubPath }), {
    status: 200,
    headers: { ...corsHeaders, 'Content-Type': 'application/json' },
  });
});

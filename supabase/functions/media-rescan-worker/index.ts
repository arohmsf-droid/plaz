// =============================================================================
// Supabase Edge Function: media-rescan-worker (F12.46C2)
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';
import { createMalwareScanner } from '../_shared/malware-scanner.ts';
import { handleMediaRescanWorker } from './handler.ts';

Deno.serve((req) =>
  handleMediaRescanWorker(req, {
    authorize: (r) => authorizeCronOrAdmin(r, ['super_admin', 'admin', 'ops_manager']),
    createAdminClient: () =>
      createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      ),
    scanObject: async (bucket, path) => {
      const scanner = createMalwareScanner();
      if (!scanner) {
        return { scanStatus: 'scan_failed', error: 'MALWARE_SCANNER_API_URL / API_KEY not configured.' };
      }
      const admin = createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      );
      const { data: blob, error } = await admin.storage.from(bucket).download(path);
      if (error || !blob) {
        return { scanStatus: 'scan_failed', error: error?.message ?? 'Failed to download object.' };
      }
      const bytes = new Uint8Array(await blob.arrayBuffer());
      const result = await scanner.scan(bytes, blob.type || 'application/octet-stream');
      return {
        scanStatus: result.status,
        error: result.status === 'scan_failed' ? (result.error ?? 'Scanner failed') : undefined,
      };
    },
  }),
);

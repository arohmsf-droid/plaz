// =============================================================================
// Supabase Edge Function: media-legal-erase-worker
// Thin Deno entrypoint delegating to ./handler.ts (uses claim_background_jobs).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';
import type { AdminClientLike } from '../_shared/types.ts';
import { handleMediaLegalEraseWorker } from './handler.ts';

Deno.serve((req) =>
  handleMediaLegalEraseWorker(req, {
    authorize: (r) => authorizeCronOrAdmin(r, ['super_admin']),
    createAdminClient: () =>
      createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      ) as unknown as AdminClientLike,
  }),
);

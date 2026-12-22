// =============================================================================
// Supabase Edge Function: verification-expiry-alerts
// Thin Deno entrypoint delegating to ./handler.ts (bucketed dedup via background_jobs).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';
import type { AdminClientLike } from '../_shared/types.ts';
import { handleVerificationExpiryAlerts } from './handler.ts';

Deno.serve((req) =>
  handleVerificationExpiryAlerts(req, {
    authorize: (r) =>
      authorizeCronOrAdmin(r, [
        'super_admin',
        'admin',
        'quality_inspector',
        'verification_reviewer',
      ]),
    createAdminClient: () =>
      createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      ) as unknown as AdminClientLike,
  }),
);

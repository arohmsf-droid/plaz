// =============================================================================
// Supabase Edge Function: notifications-dispatch
// Thin Deno entrypoint delegating to ./handler.ts (provider-independent adapters).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { authorizeCronOrAdmin } from '../_shared/auth.ts';
import type { AdminClientLike } from '../_shared/types.ts';
import { handleNotificationsDispatch } from './handler.ts';

Deno.serve((req) =>
  handleNotificationsDispatch(req, {
    authorize: (r) =>
      authorizeCronOrAdmin(r, ['super_admin', 'admin', 'ops_manager', 'support_agent']),
    createAdminClient: () =>
      createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      ) as unknown as AdminClientLike,
    getEnv: (k) => Deno.env.get(k),
  }),
);

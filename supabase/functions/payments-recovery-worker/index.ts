// =============================================================================
// Supabase Edge Function: payments-recovery-worker (Batch F4)
// Protected by CRON_SECRET or authorised ops_admin/finance_manager JWT.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import type { AdminClientLike } from '../_shared/types.ts';
import { handlePaymentsRecoveryWorker } from './handler.ts';

Deno.serve((req) => {
  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';

  return handlePaymentsRecoveryWorker(req, {
    getEnv: (k) => Deno.env.get(k),
    createAdminClient: () => createClient(supabaseUrl, serviceKey) as unknown as AdminClientLike,
    authenticateUser: async (authHeader) => {
      const userClient = createClient(supabaseUrl, anonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const {
        data: { user },
      } = await userClient.auth.getUser();
      return user ? { id: user.id } : null;
    },
  });
});

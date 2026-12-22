// =============================================================================
// Supabase Edge Function: payments-webhook
// Thin Deno entrypoint delegating to ./handler.ts (uses process_payment_capture).
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import type { AdminClientLike } from '../_shared/types.ts';
import { handlePaymentsWebhook } from './handler.ts';

Deno.serve((req) =>
  handlePaymentsWebhook(req, {
    getEnv: (k) => Deno.env.get(k),
    createAdminClient: () =>
      createClient(
        Deno.env.get('SUPABASE_URL') ?? '',
        Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '',
      ) as unknown as AdminClientLike,
  }),
);

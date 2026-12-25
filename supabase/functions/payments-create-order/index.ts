// =============================================================================
// Supabase Edge Function: payments-create-order (Batch F2 / F12.14.2)
// Thin Deno entrypoint delegating to testable `./handler.ts`.
// =============================================================================
import { createClient } from 'https://esm.sh/@supabase/supabase-js@2.50.0';
import { handlePaymentsCreateOrder } from './handler.ts';

Deno.serve(async (req) => {
  const supabaseUrl = Deno.env.get('SUPABASE_URL') ?? '';
  const serviceKey = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY') ?? '';
  const anonKey = Deno.env.get('SUPABASE_ANON_KEY') ?? '';

  return handlePaymentsCreateOrder(req, {
    getEnv: (name) => Deno.env.get(name),
    createAdminClient: () => createClient(supabaseUrl, serviceKey) as never,
    authenticateUser: async (authHeader) => {
      const userClient = createClient(supabaseUrl, anonKey, {
        global: { headers: { Authorization: authHeader } },
      });
      const {
        data: { user },
        error,
      } = await userClient.auth.getUser();
      if (error || !user) return null;
      return { id: user.id };
    },
  });
});

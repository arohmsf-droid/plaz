import { createClient } from '@supabase/supabase-js';

const url = process.env.EXPO_PUBLIC_SUPABASE_URL ?? '';
const anonKey = process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '';

export const isDeliverySupabaseConfigured = Boolean(url && anonKey);

/**
 * Browser/Mobile-safe Supabase client using ONLY the public anon key.
 * Never embed SUPABASE_SERVICE_ROLE_KEY in mobile apps.
 */
export const deliverySupabase = isDeliverySupabaseConfigured
  ? createClient(url, anonKey)
  : null;

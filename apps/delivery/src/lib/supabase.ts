import { createClient } from '@supabase/supabase-js';
import { expoSecureAuthStorage } from './secureStorage';

const url = process.env.EXPO_PUBLIC_SUPABASE_URL ?? '';
const anonKey = process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY ?? '';

export const isDeliverySupabaseConfigured = Boolean(url && anonKey);

/**
 * Single mobile-safe Supabase client using ONLY the public anon/publishable key
 * and SecureStore-backed session persistence.
 * Never embed SUPABASE_SERVICE_ROLE_KEY in mobile apps.
 */
export const deliverySupabase = isDeliverySupabaseConfigured
  ? createClient(url, anonKey, {
      auth: {
        storage: expoSecureAuthStorage,
        persistSession: true,
        autoRefreshToken: true,
        detectSessionInUrl: false,
      },
    })
  : null;

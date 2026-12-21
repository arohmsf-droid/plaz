import { createBrowserClient } from '@supabase/ssr';
import { readPublicSupabaseEnv } from './env';

export function isSupabaseConfigured(): boolean {
  return readPublicSupabaseEnv() !== null;
}

/**
 * Creates a browser-safe Supabase client using only the public anon key.
 * Returns null if Supabase Cloud environment variables are not yet configured.
 */
export function createBrowserSupabaseClient() {
  const env = readPublicSupabaseEnv();
  if (!env) {
    return null;
  }
  return createBrowserClient(env.url, env.anonKey);
}

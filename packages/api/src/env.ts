export interface SupabaseEnvConfig {
  url: string;
  anonKey: string;
}

/**
 * Reads ONLY public (browser-safe) Supabase variables.
 * Never read SUPABASE_SERVICE_ROLE_KEY in shared client code.
 */
export function readPublicSupabaseEnv(): SupabaseEnvConfig | null {
  const url = process.env.NEXT_PUBLIC_SUPABASE_URL?.trim();
  const anonKey = process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY?.trim();

  if (!url || !anonKey) {
    return null;
  }
  if (url.includes('YOUR_PROJECT_REF') || anonKey.includes('YOUR_SUPABASE_ANON_KEY')) {
    return null;
  }

  return { url, anonKey };
}

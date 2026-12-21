import { cookies } from 'next/headers';
import { isSupabaseConfigured } from '@plaz/api';
import { DEV_PREVIEW_COOKIE, isDevPreviewAllowed } from '@/lib/auth-mode';
import { createServerSupabaseClient } from '@/lib/supabase-server';
import { AdminShell } from '@/components/AdminShell';

export default async function AdminLayout({ children }: { children: React.ReactNode }) {
  const supabaseConfigured = isSupabaseConfigured();
  const cookieStore = await cookies();
  const isPreviewMode =
    !supabaseConfigured &&
    isDevPreviewAllowed() &&
    cookieStore.get(DEV_PREVIEW_COOKIE)?.value === '1';

  let userEmail: string | null = null;
  if (supabaseConfigured) {
    const supabase = await createServerSupabaseClient();
    if (supabase) {
      const {
        data: { user },
      } = await supabase.auth.getUser();
      userEmail = user?.email ?? null;
    }
  }

  return (
    <AdminShell isPreviewMode={isPreviewMode} userEmail={userEmail}>
      {children}
    </AdminShell>
  );
}

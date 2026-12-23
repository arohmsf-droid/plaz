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
  let userRoles: string[] = [];
  if (supabaseConfigured) {
    const supabase = await createServerSupabaseClient();
    if (supabase) {
      const {
        data: { user },
      } = await supabase.auth.getUser();
      userEmail = user?.email ?? null;
      if (user?.id) {
        const { data: roleRows } = await supabase
          .from('user_roles')
          .select('role')
          .eq('user_id', user.id);
        userRoles = (roleRows ?? [])
          .map((r) => String((r as { role?: string }).role ?? ''))
          .filter(Boolean);
      }
    }
  }

  return (
    <AdminShell isPreviewMode={isPreviewMode} userEmail={userEmail} userRoles={userRoles}>
      {children}
    </AdminShell>
  );
}

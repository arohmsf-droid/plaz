import { isSupabaseConfigured } from '@plaz/api';
import { isDevPreviewAllowed } from '@/lib/auth-mode';
import { LoginForm } from '@/components/LoginForm';

interface LoginPageProps {
  searchParams: Promise<{ reason?: string }>;
}

export default async function LoginPage({ searchParams }: LoginPageProps) {
  const params = await searchParams;
  const supabaseConfigured = isSupabaseConfigured();
  const allowDevPreview = isDevPreviewAllowed();

  return (
    <main className="flex min-h-screen flex-col items-center justify-center px-4 py-10">
      <LoginForm
        supabaseConfigured={supabaseConfigured}
        allowDevPreview={allowDevPreview}
        initialReason={params.reason}
      />
      <div className="mt-6 text-center text-[11px] text-slate-500">
        PLAZ Verified Local Products Marketplace • Phase 1 Foundation
      </div>
    </main>
  );
}

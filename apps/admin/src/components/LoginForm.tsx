'use client';

import { useState, type FormEvent } from 'react';
import { useRouter } from 'next/navigation';
import { AlertTriangle, Eye, Lock, Mail, ShieldCheck } from 'lucide-react';
import { createBrowserSupabaseClient } from '@plaz/api';
import { loginSchema } from '@plaz/validation';
import { ADMIN_PORTAL_ROLES, type PlazRole } from '@plaz/types';
import { DEV_PREVIEW_COOKIE } from '@/lib/auth-mode';

interface LoginFormProps {
  supabaseConfigured: boolean;
  allowDevPreview: boolean;
  initialReason?: string;
}

export function LoginForm({
  supabaseConfigured,
  allowDevPreview,
  initialReason,
}: LoginFormProps) {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [error, setError] = useState<string | null>(
    initialReason === 'forbidden'
      ? 'This account does not hold an authorized PLAZ Admin Portal role.'
      : null,
  );
  const [submitting, setSubmitting] = useState(false);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    setError(null);

    const parsed = loginSchema.safeParse({ email, password });
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? 'Invalid login input.');
      return;
    }

    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError(
        'Supabase Cloud credentials are not configured yet. Add NEXT_PUBLIC_SUPABASE_URL and NEXT_PUBLIC_SUPABASE_ANON_KEY to apps/admin/.env.local.',
      );
      return;
    }

    setSubmitting(true);
    try {
      const { data, error: signInError } = await supabase.auth.signInWithPassword({
        email: parsed.data.email,
        password: parsed.data.password,
      });

      if (signInError || !data.user) {
        setError(signInError?.message ?? 'Sign-in failed. Please verify your credentials.');
        return;
      }

      const { data: roleRows, error: roleError } = await supabase
        .from('user_roles')
        .select('role')
        .eq('user_id', data.user.id);

      if (roleError) {
        await supabase.auth.signOut();
        setError('Unable to verify account role permissions. Please contact a super admin.');
        return;
      }

      const isAllowed = (roleRows ?? []).some((row) =>
        ADMIN_PORTAL_ROLES.includes(row.role as PlazRole),
      );

      if (!isAllowed) {
        await supabase.auth.signOut();
        setError('Access denied: this account does not have an Admin Portal role.');
        return;
      }

      router.push('/admin');
      router.refresh();
    } finally {
      setSubmitting(false);
    }
  }

  function handleEnterDevPreview() {
    document.cookie = `${DEV_PREVIEW_COOKIE}=1; path=/; max-age=86400; SameSite=Lax`;
    router.push('/admin');
    router.refresh();
  }

  return (
    <div className="plaz-panel w-full max-w-md p-7 sm:p-8">
      <div className="mb-6 flex items-center gap-3">
        <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-gradient-to-br from-blue-500 to-sky-400 text-lg font-bold text-white shadow-lg shadow-blue-900/50">
          P
        </div>
        <div>
          <h1 className="text-xl font-semibold tracking-tight text-white">PLAZ Admin Portal</h1>
          <p className="text-xs text-slate-400">
            Authorized operations, compliance &amp; finance personnel only
          </p>
        </div>
      </div>

      {!supabaseConfigured && (
        <div className="mb-5 rounded-lg border border-amber-400/30 bg-amber-500/10 p-3.5 text-xs leading-relaxed text-amber-100">
          <div className="mb-1 flex items-center gap-2 font-semibold text-amber-200">
            <AlertTriangle className="h-4 w-4 shrink-0" />
            <span>Supabase Cloud Not Connected Yet</span>
          </div>
          <p className="text-amber-100/85">
            Copy <code className="rounded bg-black/30 px-1 py-0.5">.env.example</code> to{' '}
            <code className="rounded bg-black/30 px-1 py-0.5">apps/admin/.env.local</code> and add
            your Supabase Cloud URL &amp; anon key to enable real authentication.
          </p>
        </div>
      )}

      {error && (
        <div
          role="alert"
          className="mb-5 rounded-lg border border-red-400/35 bg-red-500/15 px-3.5 py-2.5 text-xs text-red-100"
        >
          {error}
        </div>
      )}

      <form onSubmit={handleSubmit} className="space-y-4">
        <div>
          <label htmlFor="email" className="mb-1.5 block text-xs font-medium text-slate-300">
            Work Email
          </label>
          <div className="relative">
            <Mail className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
            <input
              id="email"
              name="email"
              type="email"
              autoComplete="email"
              required
              value={email}
              onChange={(e) => setEmail(e.target.value)}
              placeholder="admin@plaz.example"
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2.5 pl-10 pr-3 text-sm text-white placeholder-slate-500 outline-none transition focus:border-sky-400/70 focus:ring-2 focus:ring-sky-400/20"
            />
          </div>
        </div>

        <div>
          <label htmlFor="password" className="mb-1.5 block text-xs font-medium text-slate-300">
            Password
          </label>
          <div className="relative">
            <Lock className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
            <input
              id="password"
              name="password"
              type="password"
              autoComplete="current-password"
              required
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              placeholder="••••••••"
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2.5 pl-10 pr-3 text-sm text-white placeholder-slate-500 outline-none transition focus:border-sky-400/70 focus:ring-2 focus:ring-sky-400/20"
            />
          </div>
        </div>

        <button
          type="submit"
          disabled={submitting || !supabaseConfigured}
          className="flex w-full items-center justify-center gap-2 rounded-lg bg-blue-600 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-blue-500 disabled:cursor-not-allowed disabled:opacity-50"
        >
          <ShieldCheck className="h-4 w-4" />
          <span>{submitting ? 'Verifying Access…' : 'Sign In to Admin Portal'}</span>
        </button>
      </form>

      {!supabaseConfigured && allowDevPreview && (
        <div className="mt-5 border-t border-white/10 pt-5">
          <button
            type="button"
            onClick={handleEnterDevPreview}
            className="flex w-full items-center justify-center gap-2 rounded-lg border border-sky-400/35 bg-sky-500/10 px-4 py-2.5 text-xs font-semibold text-sky-200 transition hover:bg-sky-500/20"
          >
            <Eye className="h-4 w-4" />
            <span>Preview Admin Shell (Read-Only, Dev Only, No Data)</span>
          </button>
        </div>
      )}

      <p className="mt-5 text-center text-[11px] leading-relaxed text-slate-400">
        Protected by Supabase Auth, RBAC (<code className="text-slate-300">public.user_roles</code>)
        &amp; PostgreSQL Row Level Security. Service-role keys are never sent to the browser.
      </p>
    </div>
  );
}

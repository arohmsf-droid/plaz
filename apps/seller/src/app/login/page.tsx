'use client';

import { useState, type FormEvent } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { AlertTriangle, Eye, EyeOff, Lock, Mail } from 'lucide-react';
import { createBrowserSupabaseClient, getCurrentUserRoles, hasAnyRole, isSupabaseConfigured } from '@plaz/api';
import { loginSchema } from '@plaz/validation';

export default function SellerLoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const configured = isSupabaseConfigured();

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setError(null);
    const parsed = loginSchema.safeParse({ email, password });
    if (!parsed.success) {
      setError(parsed.error.issues[0]?.message ?? 'Invalid input.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError('Supabase Cloud is not configured in apps/seller/.env.local yet.');
      return;
    }
    setLoading(true);
    const { error: err } = await supabase.auth.signInWithPassword(parsed.data);
    if (err) {
      setLoading(false);
      setError(err.message);
      return;
    }
    const { data: roles, error: roleErr } = await getCurrentUserRoles(supabase);
    const resolvedRoles = roles ?? [];
    if (!roleErr && resolvedRoles.length === 0) {
      setLoading(false);
      router.push('/register');
      router.refresh();
      return;
    }
    const allowed =
      !roleErr &&
      hasAnyRole(resolvedRoles, ['seller', 'super_admin', 'admin', 'ops_manager']);
    if (!allowed) {
      await supabase.auth.signOut();
      setLoading(false);
      setError('This account does not have seller portal access.');
      return;
    }
    setLoading(false);
    router.push('/seller');
    router.refresh();
  }

  return (
    <main className="flex min-h-screen items-center justify-center px-4 py-10">
      <div className="plaz-panel w-full max-w-md p-7">
        <div className="mb-5 flex items-center gap-3">
          <div className="flex h-10 w-10 items-center justify-center rounded-xl bg-gradient-to-br from-emerald-500 to-sky-400 font-bold text-white">
            P
          </div>
          <div>
            <h1 className="text-xl font-semibold text-white">PLAZ Seller Login</h1>
            <p className="text-xs text-slate-400">Manage catalog, compliance &amp; settlements</p>
          </div>
        </div>

        {!configured && (
          <div className="mb-4 flex items-start gap-2 rounded-lg border border-amber-400/30 bg-amber-500/10 p-3 text-xs text-amber-100">
            <AlertTriangle className="mt-0.5 h-4 w-4 shrink-0 text-amber-300" />
            <span>Supabase Cloud not linked yet. Configure apps/seller/.env.local to sign in.</span>
          </div>
        )}
        {error && (
          <div className="mb-4 rounded-lg border border-red-400/30 bg-red-500/15 p-3 text-xs text-red-100">
            {error}
          </div>
        )}

        <form onSubmit={onSubmit} className="space-y-4">
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Email</span>
            <div className="relative">
              <Mail className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <input
                type="email"
                required
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2.5 pl-10 pr-3 text-sm text-white"
              />
            </div>
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Password</span>
            <div className="relative">
              <Lock className="absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <input
                type={showPassword ? 'text' : 'password'}
                required
                value={password}
                onChange={(e) => setPassword(e.target.value)}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2.5 pl-10 pr-10 text-sm text-white"
              />
              <button
                type="button"
                onClick={() => setShowPassword((prev) => !prev)}
                aria-label={showPassword ? 'Hide password' : 'Show password'}
                className="absolute right-2.5 top-1/2 -translate-y-1/2 rounded p-1 text-slate-400 hover:text-white focus:outline-none focus:ring-1 focus:ring-emerald-400"
              >
                {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
              </button>
            </div>
          </label>
          <button
            type="submit"
            disabled={loading || !configured}
            className="w-full rounded-lg bg-emerald-600 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
          >
            {loading ? 'Signing in…' : 'Sign In'}
          </button>
        </form>

        <div className="mt-5 flex justify-between text-xs text-slate-400">
          <Link href="/register" className="text-emerald-300 hover:text-emerald-200">
            New seller? Register →
          </Link>
          <Link href="/seller" className="hover:text-white">
            Explore Workspace
          </Link>
        </div>
      </div>
    </main>
  );
}

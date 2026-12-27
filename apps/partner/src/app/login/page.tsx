'use client';

import { Suspense, useState } from 'react';
import Link from 'next/link';
import { useRouter, useSearchParams } from 'next/navigation';
import { Eye, EyeOff, Lock } from 'lucide-react';
import { ADMIN_PORTAL_ROLES } from '@plaz/types';
import {
  createBrowserSupabaseClient,
  getCurrentUserRoles,
  hasAnyRole,
  isSupabaseConfigured,
} from '@plaz/api';

function PartnerLoginForm() {
  const router = useRouter();
  const params = useSearchParams();
  const reason = params.get('reason');
  const next = params.get('next') ?? '/hubs';

  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(
    reason === 'forbidden'
      ? 'This account does not have delivery_partner or admin access.'
      : reason === 'unconfigured'
        ? 'Supabase Cloud environment variables are not configured.'
        : null,
  );

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    if (!isSupabaseConfigured()) {
      setError('Supabase Cloud is not configured.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const { error: signErr } = await supabase.auth.signInWithPassword({ email: email.trim(), password });
    if (signErr) {
      setError(signErr.message);
      setLoading(false);
      return;
    }
    const rolesRes = await getCurrentUserRoles(supabase);
    const resolvedRoles = rolesRes.data ?? [];
    if (!rolesRes.error && resolvedRoles.length === 0) {
      setLoading(false);
      router.push('/register');
      router.refresh();
      return;
    }
    if (rolesRes.error || !rolesRes.data || !hasAnyRole(resolvedRoles, ['delivery_partner', ...ADMIN_PORTAL_ROLES])) {
      await supabase.auth.signOut();
      setError('Forbidden: delivery_partner or authorized ops role required.');
      setLoading(false);
      return;
    }
    router.push(next.startsWith('/') ? next : '/hubs');
    router.refresh();
  }

  return (
    <div className="mx-auto max-w-md py-10">
      <form onSubmit={(e) => void handleSubmit(e)} className="plaz-panel space-y-4 p-6">
        <div className="flex items-center gap-2 text-white">
          <Lock className="h-4 w-4 text-amber-300" />
          <h1 className="text-lg font-semibold">Partner Sign In</h1>
        </div>
        {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">{error}</div>}
        <label className="block text-xs text-slate-300">
          <span className="mb-1 block">Email</span>
          <input
            type="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
          />
        </label>
        <label className="block text-xs text-slate-300">
          <span className="mb-1 block">Password</span>
          <div className="relative">
            <input
              type={showPassword ? 'text' : 'password'}
              required
              value={password}
              onChange={(e) => setPassword(e.target.value)}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 py-2 pl-3 pr-10 text-sm text-white"
            />
            <button
              type="button"
              onClick={() => setShowPassword((prev) => !prev)}
              aria-label={showPassword ? 'Hide password' : 'Show password'}
              className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-1 text-slate-400 hover:text-white focus:outline-none focus:ring-1 focus:ring-amber-400"
            >
              {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
            </button>
          </div>
        </label>
        <button
          type="submit"
          disabled={loading}
          className="w-full rounded bg-amber-500 py-2 text-xs font-semibold text-slate-950 hover:bg-amber-400 disabled:opacity-50"
        >
          {loading ? 'Signing in...' : 'Sign In'}
        </button>
        <Link href="/register" className="block text-center text-xs text-amber-300 hover:underline">
          New delivery partner? Register &amp; complete KYC →
        </Link>
      </form>
    </div>
  );
}

export default function PartnerLoginPage() {
  return (
    <Suspense fallback={<div className="mx-auto max-w-md py-10 text-xs text-slate-400">Loading sign in...</div>}>
      <PartnerLoginForm />
    </Suspense>
  );
}

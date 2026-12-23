'use client';

import { useState, type FormEvent } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';
import { loginSchema } from '@plaz/validation';

export default function CustomerLoginPage() {
  const router = useRouter();
  const [email, setEmail] = useState('');
  const [password, setPassword] = useState('');
  const [msg, setMsg] = useState<string | null>(null);
  const configured = isSupabaseConfigured();

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    const parsed = loginSchema.safeParse({ email, password });
    if (!parsed.success) return setMsg(parsed.error.issues[0]?.message ?? 'Invalid input');
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return setMsg('Supabase Cloud is not configured in apps/customer/.env.local.');
    const { error } = await supabase.auth.signInWithPassword(parsed.data);
    if (error) return setMsg(error.message);
    router.push('/');
    router.refresh();
  }

  return (
    <div className="mx-auto max-w-md">
      <div className="plaz-panel p-7">
        <h1 className="text-xl font-semibold text-white">Customer Sign In</h1>
        <p className="mt-1 text-xs text-slate-400">Track orders, pre-orders, subscriptions &amp; support</p>
        {!configured && (
          <div className="mt-4 rounded-lg border border-amber-400/30 bg-amber-500/10 p-3 text-xs text-amber-100">
            Configure <code className="bg-black/30 px-1">apps/customer/.env.local</code> to sign in.
          </div>
        )}
        {msg && (
          <div className="mt-4 rounded-lg border border-red-400/30 bg-red-500/15 p-3 text-xs text-red-100">
            {msg}
          </div>
        )}
        <form onSubmit={onSubmit} className="mt-5 space-y-4">
          <input
            type="email"
            placeholder="Email address"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
          />
          <input
            type="password"
            placeholder="Password"
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2.5 text-sm text-white"
          />
          <button
            type="submit"
            disabled={!configured}
            className="w-full rounded-lg bg-blue-600 py-2.5 text-sm font-semibold text-white hover:bg-blue-500 disabled:opacity-50"
          >
            Sign In
          </button>
        </form>
        <Link href="/register" className="mt-4 block text-center text-xs text-sky-300 hover:underline">
          New to PLAZ? Create customer account →
        </Link>
      </div>
    </div>
  );
}

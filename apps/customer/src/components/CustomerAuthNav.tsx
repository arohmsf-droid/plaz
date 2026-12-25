'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { LogOut, User } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';
import { NotificationBell } from './NotificationBell';

export function CustomerAuthNav() {
  const router = useRouter();
  const [loading, setLoading] = useState(true);
  const [email, setEmail] = useState<string | null>(null);
  const [signingOut, setSigningOut] = useState(false);

  useEffect(() => {
    if (!isSupabaseConfigured()) {
      setEmail(null);
      setLoading(false);
      return;
    }

    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setEmail(null);
      setLoading(false);
      return;
    }

    let active = true;

    void supabase.auth.getUser().then(({ data }) => {
      if (!active) return;
      setEmail(data.user?.email ?? null);
      setLoading(false);
    });

    const { data: authListener } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      setEmail(session?.user?.email ?? null);
      setLoading(false);
    });

    return () => {
      active = false;
      authListener.subscription.unsubscribe();
    };
  }, []);

  async function handleSignOut() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSigningOut(true);
    await supabase.auth.signOut();
    setEmail(null);
    setSigningOut(false);
    router.push('/');
    router.refresh();
  }

  if (loading) {
    return (
      <div className="inline-flex h-[30px] w-[78px] items-center justify-center rounded-lg border border-white/10 bg-white/5 text-[11px] text-slate-400">
        ...
      </div>
    );
  }

  if (!email) {
    return (
      <Link
        href="/login"
        className="inline-flex items-center gap-1.5 rounded-lg bg-blue-600 px-3 py-1.5 text-xs font-semibold text-white hover:bg-blue-500"
      >
        <User className="h-3.5 w-3.5" />
        Sign In
      </Link>
    );
  }

  return (
    <div className="flex min-w-0 items-center gap-1.5 sm:gap-2">
      <NotificationBell />
      <Link
        href="/orders"
        title={email}
        className="inline-flex min-w-0 max-w-[120px] items-center gap-1.5 rounded-lg border border-emerald-400/25 bg-emerald-500/10 px-2 py-1.5 text-xs font-medium text-emerald-100 hover:bg-emerald-500/20 sm:max-w-[160px] sm:px-2.5"
      >
        <User className="h-3.5 w-3.5 shrink-0 text-emerald-300" />
        <span className="truncate">{email}</span>
      </Link>
      <button
        type="button"
        onClick={() => void handleSignOut()}
        disabled={signingOut}
        className="inline-flex shrink-0 items-center gap-1 whitespace-nowrap rounded-lg border border-white/15 bg-white/5 px-2 py-1.5 text-xs font-medium text-slate-200 hover:bg-white/10 disabled:opacity-50 sm:px-2.5"
      >
        <LogOut className="h-3.5 w-3.5 shrink-0" />
        <span>{signingOut ? 'Signing out...' : 'Sign Out'}</span>
      </button>
    </div>
  );
}

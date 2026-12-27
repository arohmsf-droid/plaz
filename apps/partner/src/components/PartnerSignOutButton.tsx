'use client';

import { useEffect, useState } from 'react';
import { useRouter } from 'next/navigation';
import { LogOut } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

export function PartnerSignOutButton() {
  const router = useRouter();
  const [signingOut, setSigningOut] = useState(false);
  const [authResolved, setAuthResolved] = useState(false);
  const [isAuthenticated, setIsAuthenticated] = useState(false);

  useEffect(() => {
    let active = true;
    if (!isSupabaseConfigured()) {
      setIsAuthenticated(false);
      setAuthResolved(true);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setIsAuthenticated(false);
      setAuthResolved(true);
      return;
    }

    void supabase.auth
      .getUser()
      .then(({ data, error }) => {
        if (!active) return;
        setIsAuthenticated(!error && Boolean(data.user));
        setAuthResolved(true);
      })
      .catch(() => {
        if (!active) return;
        setIsAuthenticated(false);
        setAuthResolved(true);
      });

    const {
      data: { subscription },
    } = supabase.auth.onAuthStateChange((_event, session) => {
      if (!active) return;
      setIsAuthenticated(Boolean(session?.user));
      setAuthResolved(true);
    });

    return () => {
      active = false;
      subscription.unsubscribe();
    };
  }, []);

  async function handleSignOut() {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSigningOut(true);
    await supabase.auth.signOut();
    setSigningOut(false);
    setIsAuthenticated(false);
    router.push('/login');
    router.refresh();
  }

  if (!authResolved || !isAuthenticated) return null;

  return (
    <button
      type="button"
      onClick={() => void handleSignOut()}
      disabled={signingOut}
      className="inline-flex items-center gap-1 rounded-lg border border-white/15 bg-white/5 px-2 py-1 text-[11px] font-medium text-slate-200 hover:bg-white/10 disabled:opacity-50"
    >
      <LogOut className="h-3.5 w-3.5" />
      <span>{signingOut ? 'Signing out...' : 'Sign Out'}</span>
    </button>
  );
}

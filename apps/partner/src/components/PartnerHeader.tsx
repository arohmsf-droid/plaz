'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { usePathname } from 'next/navigation';
import { Bike, CheckSquare, IndianRupee, LogIn, QrCode, ShieldAlert, Warehouse } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';
import { NotificationBell } from '@/components/NotificationBell';
import { PartnerSignOutButton } from '@/components/PartnerSignOutButton';

const AUTH_ROUTES = new Set(['/login', '/register']);

export function PartnerHeader() {
  const pathname = usePathname() ?? '';
  const isAuthRoute = AUTH_ROUTES.has(pathname);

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

  const showOperationalChrome = !isAuthRoute && authResolved && isAuthenticated;
  const showSignInLink = authResolved && !isAuthenticated && pathname !== '/login';

  return (
    <header className="sticky top-0 z-20 border-b border-white/10 bg-plaz-navy-950/85 backdrop-blur-md">
      <div className="mx-auto flex h-16 max-w-5xl items-center justify-between px-4">
        <Link href="/" className="flex items-center gap-2.5">
          <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-gradient-to-br from-amber-500 to-orange-500 text-sm font-bold text-white">
            P
          </div>
          <div className="leading-tight">
            <div className="text-base font-semibold text-white">PLAZ Partner</div>
            <div className="text-[10px] text-amber-300">Delivery &amp; Custody Web App</div>
          </div>
        </Link>

        {showOperationalChrome && (
          <nav className="hidden items-center gap-4 text-xs text-slate-300 sm:flex">
            <Link href="/" className="inline-flex items-center gap-1 hover:text-white">
              <Bike className="h-3.5 w-3.5" /> Tasks
            </Link>
            <Link href="/scan" className="inline-flex items-center gap-1 hover:text-white">
              <QrCode className="h-3.5 w-3.5" /> Custody Scan
            </Link>
            <Link href="/hubs" className="inline-flex items-center gap-1 hover:text-white">
              <Warehouse className="h-3.5 w-3.5" /> Hub Receiving
            </Link>
            <Link href="/pod" className="inline-flex items-center gap-1 hover:text-white">
              <CheckSquare className="h-3.5 w-3.5" /> POD
            </Link>
            <Link href="/earnings" className="inline-flex items-center gap-1 hover:text-white">
              <IndianRupee className="h-3.5 w-3.5" /> Earnings
            </Link>
            <Link href="/incidents" className="inline-flex items-center gap-1 hover:text-white">
              <ShieldAlert className="h-3.5 w-3.5" /> Incidents
            </Link>
          </nav>
        )}

        <div className="flex items-center gap-2">
          {showOperationalChrome && (
            <>
              <NotificationBell />
              <PartnerSignOutButton />
            </>
          )}
          {showSignInLink && (
            <Link
              href="/login"
              className="inline-flex items-center gap-1 rounded-lg border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] font-medium text-slate-200 hover:bg-white/10"
            >
              <LogIn className="h-3.5 w-3.5" />
              <span>Sign In</span>
            </Link>
          )}
        </div>
      </div>
      {showOperationalChrome && (
        <nav
          aria-label="Mobile partner navigation"
          className="flex items-center gap-4 overflow-x-auto border-t border-white/10 px-4 py-2 text-xs text-slate-300 sm:hidden"
        >
          <Link href="/" className="whitespace-nowrap hover:text-white">Tasks</Link>
          <Link href="/scan" className="whitespace-nowrap hover:text-white">Scan</Link>
          <Link href="/hubs" className="whitespace-nowrap hover:text-white">Hubs</Link>
          <Link href="/pod" className="whitespace-nowrap hover:text-white">POD</Link>
          <Link href="/earnings" className="whitespace-nowrap hover:text-white">Earnings</Link>
          <Link href="/incidents" className="whitespace-nowrap hover:text-white">Incidents</Link>
        </nav>
      )}
    </header>
  );
}

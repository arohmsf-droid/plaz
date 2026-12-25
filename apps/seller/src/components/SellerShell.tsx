'use client';

import { useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import {
  BadgeCheck,
  Boxes,
  CalendarClock,
  FileUp,
  IndianRupee,
  LayoutDashboard,
  LogOut,
  Menu,
  PackagePlus,
  Repeat,
  ShoppingBag,
  Store,
  X,
} from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';
import { NotificationBell } from './NotificationBell';

export const SELLER_NAV = [
  { slug: 'dashboard', label: 'Dashboard', href: '/seller', icon: LayoutDashboard },
  { slug: 'profile', label: 'Business Profile', href: '/seller/profile', icon: Store },
  { slug: 'kyc', label: 'KYC & Documents', href: '/seller/kyc', icon: FileUp },
  { slug: 'products', label: 'Products & Pack Rules', href: '/seller/products', icon: PackagePlus },
  { slug: 'offers', label: 'Dated Daily Offers', href: '/seller/offers', icon: CalendarClock },
  { slug: 'acceptance', label: 'Order Acceptance Queue', href: '/seller/acceptance', icon: ShoppingBag },
  { slug: 'production', label: 'Production & Prep Sheet', href: '/seller/production', icon: Boxes },
  { slug: 'inventory', label: 'Inventory & Batches', href: '/seller/inventory', icon: Boxes },
  { slug: 'orders', label: 'Hub Handover & Orders', href: '/seller/orders', icon: ShoppingBag },
  { slug: 'subscriptions', label: 'Subscriptions', href: '/seller/subscriptions', icon: Repeat },
  { slug: 'verification', label: 'Tags (B/G/O) & Labs', href: '/seller/verification', icon: BadgeCheck },
  { slug: 'earnings', label: 'Earnings & Settlements', href: '/seller/earnings', icon: IndianRupee },
  { slug: 'knowledge', label: 'Guidance Centre', href: '/seller/knowledge', icon: BadgeCheck },
];

export function SellerShell({ children }: { children: React.ReactNode }) {
  const pathname = usePathname();
  const router = useRouter();
  const [open, setOpen] = useState(false);
  const [signingOut, setSigningOut] = useState(false);

  async function handleSignOut() {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSigningOut(true);
    await supabase.auth.signOut();
    setSigningOut(false);
    router.push('/login');
    router.refresh();
  }

  return (
    <div className="flex min-h-screen">
      {open && (
        <button
          type="button"
          aria-label="Close navigation"
          onClick={() => setOpen(false)}
          className="fixed inset-0 z-30 bg-black/60 lg:hidden"
        />
      )}
      <aside
        className={`fixed inset-y-0 left-0 z-40 flex w-64 flex-col border-r border-white/10 bg-plaz-navy-900/95 backdrop-blur-xl transition-transform lg:sticky lg:top-0 lg:h-screen lg:translate-x-0 ${
          open ? 'translate-x-0' : '-translate-x-full'
        }`}
      >
        <div className="flex h-16 items-center justify-between border-b border-white/10 px-4">
          <Link href="/seller" className="flex items-center gap-3">
            <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-gradient-to-br from-emerald-500 to-sky-400 text-sm font-bold text-white">
              P
            </div>
            <div className="leading-tight">
              <div className="text-base font-semibold text-white">PLAZ</div>
              <div className="text-[11px] font-medium text-emerald-300/90">Seller Portal</div>
            </div>
          </Link>
          <button
            type="button"
            aria-label="Close menu"
            onClick={() => setOpen(false)}
            className="rounded p-1 text-slate-300 hover:bg-white/10 lg:hidden"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        <nav className="flex-1 overflow-y-auto px-3 py-4">
          <ul className="space-y-1">
            {SELLER_NAV.map((item) => {
              const Icon = item.icon;
              const active =
                item.href === '/seller' ? pathname === '/seller' : pathname.startsWith(item.href);
              return (
                <li key={item.slug}>
                  <Link
                    href={item.href}
                    onClick={() => setOpen(false)}
                    className={`flex items-center gap-3 rounded-lg px-3 py-2 text-sm font-medium transition ${
                      active
                        ? 'bg-emerald-500/20 text-white ring-1 ring-emerald-400/35'
                        : 'text-slate-300 hover:bg-white/5 hover:text-white'
                    }`}
                  >
                    <Icon className="h-4 w-4 shrink-0" />
                    <span>{item.label}</span>
                  </Link>
                </li>
              );
            })}
          </ul>
        </nav>

        <div className="border-t border-white/10 p-3 text-xs">
          <Link
            href="/register"
            className="block rounded-lg border border-white/10 bg-white/5 px-3 py-2 text-center text-slate-200 hover:bg-white/10"
          >
            Seller Onboarding Form
          </Link>
          <Link
            href="/login"
            className="mt-2 block px-3 py-1.5 text-center text-slate-400 hover:text-white"
          >
            Sign In / Switch Account
          </Link>
        </div>
      </aside>

      <div className="flex min-w-0 flex-1 flex-col">
        <header className="sticky top-0 z-20 flex h-16 items-center justify-between border-b border-white/10 bg-plaz-navy-950/80 px-4 backdrop-blur-md sm:px-6">
          <button
            type="button"
            aria-label="Open menu"
            onClick={() => setOpen(true)}
            className="rounded-lg border border-white/10 bg-white/5 p-2 text-slate-200 lg:hidden"
          >
            <Menu className="h-4 w-4" />
          </button>
          <span className="text-xs text-slate-400">
            PLAZ Verified Seller Workspace • Hub-and-Spoke Fulfilment
          </span>
          <div className="flex items-center gap-2">
            <NotificationBell />
            <button
              type="button"
              onClick={() => void handleSignOut()}
              disabled={signingOut}
              className="inline-flex items-center gap-1 rounded-lg border border-white/15 bg-white/5 px-2.5 py-1.5 text-[11px] font-medium text-slate-200 hover:bg-white/10 disabled:opacity-50"
            >
              <LogOut className="h-3.5 w-3.5" />
              <span>{signingOut ? 'Signing out...' : 'Sign Out'}</span>
            </button>
          </div>
        </header>
        <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-6 sm:px-6">{children}</main>
      </div>
    </div>
  );
}

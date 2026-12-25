'use client';

import { useState } from 'react';
import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import {
  ChevronLeft,
  ChevronRight,
  LogOut,
  Menu,
  ShieldCheck,
  X,
} from 'lucide-react';
import { createBrowserSupabaseClient } from '@plaz/api';
import { ADMIN_NAV_GROUPS } from '@/lib/nav';
import { DEV_PREVIEW_COOKIE } from '@/lib/auth-mode';
import { cn } from '@/lib/cn';
import { SidebarIcon } from './SidebarIcon';
import { NotificationBell } from './NotificationBell';

interface AdminShellProps {
  children: React.ReactNode;
  isPreviewMode: boolean;
  userEmail: string | null;
  userRoles?: string[];
}

export function AdminShell({ children, isPreviewMode, userEmail, userRoles = [] }: AdminShellProps) {
  const pathname = usePathname();
  const router = useRouter();
  const [collapsed, setCollapsed] = useState(false);
  const [mobileOpen, setMobileOpen] = useState(false);

  async function handleSignOut() {
    if (isPreviewMode) {
      document.cookie = `${DEV_PREVIEW_COOKIE}=; path=/; max-age=0; SameSite=Lax`;
      router.push('/login');
      router.refresh();
      return;
    }

    const supabase = createBrowserSupabaseClient();
    if (supabase) {
      await supabase.auth.signOut();
    }
    router.push('/login');
    router.refresh();
  }

  return (
    <div className="flex min-h-screen">
      {/* Mobile backdrop */}
      {mobileOpen && (
        <button
          type="button"
          aria-label="Close navigation menu"
          onClick={() => setMobileOpen(false)}
          className="fixed inset-0 z-30 bg-black/60 backdrop-blur-sm lg:hidden"
        />
      )}

      {/* Sidebar */}
      <aside
        className={cn(
          'fixed inset-y-0 left-0 z-40 flex flex-col border-r border-white/10 bg-plaz-navy-900/95 backdrop-blur-xl transition-all duration-200 lg:sticky lg:top-0 lg:h-screen',
          collapsed ? 'w-[76px]' : 'w-64',
          mobileOpen ? 'translate-x-0' : '-translate-x-full lg:translate-x-0',
        )}
      >
        {/* Brand */}
        <div className="flex h-16 shrink-0 items-center justify-between border-b border-white/10 px-4">
          <Link href="/admin" className="flex items-center gap-3 overflow-hidden">
            <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-gradient-to-br from-blue-500 to-sky-400 text-sm font-bold text-white shadow-lg shadow-blue-900/50">
              P
            </div>
            {!collapsed && (
              <div className="leading-tight">
                <div className="text-base font-semibold tracking-wide text-white">PLAZ</div>
                <div className="text-[11px] font-medium text-sky-300/80">Admin Portal</div>
              </div>
            )}
          </Link>

          <button
            type="button"
            onClick={() => setMobileOpen(false)}
            aria-label="Close sidebar"
            className="rounded-md p-1.5 text-slate-300 hover:bg-white/10 hover:text-white lg:hidden"
          >
            <X className="h-4 w-4" />
          </button>
        </div>

        {/* Navigation Groups */}
        <nav className="flex-1 overflow-y-auto px-3 py-4">
          <div className="space-y-5">
            {ADMIN_NAV_GROUPS.map((group) => (
              <div key={group.label}>
                {!collapsed && (
                  <div className="mb-2 px-2.5 text-[10px] font-semibold uppercase tracking-[0.14em] text-slate-400">
                    {group.label}
                  </div>
                )}
                <ul className="space-y-1">
                  {group.items.map((item) => {
                    const active =
                      item.href === '/admin'
                        ? pathname === '/admin'
                        : pathname.startsWith(item.href);
                    return (
                      <li key={item.slug}>
                        <Link
                          href={item.href}
                          onClick={() => setMobileOpen(false)}
                          title={collapsed ? item.label : undefined}
                          className={cn(
                            'group flex items-center gap-3 rounded-lg px-2.5 py-2 text-sm font-medium transition-colors',
                            active
                              ? 'bg-blue-600/25 text-white ring-1 ring-blue-400/35'
                              : 'text-slate-300 hover:bg-white/5 hover:text-white',
                            collapsed && 'justify-center px-0',
                          )}
                        >
                          <SidebarIcon
                            name={item.icon}
                            className={cn(
                              'h-4 w-4 shrink-0',
                              active ? 'text-sky-300' : 'text-slate-400 group-hover:text-slate-200',
                            )}
                          />
                          {!collapsed && (
                            <>
                              <span className="flex-1 truncate">{item.label}</span>
                              {item.phase !== 'Phase 1' && (
                                <span className="rounded bg-white/5 px-1.5 py-0.5 text-[10px] font-medium text-slate-400">
                                  {item.phase.replace('Phase ', 'P')}
                                </span>
                              )}
                            </>
                          )}
                        </Link>
                      </li>
                    );
                  })}
                </ul>
              </div>
            ))}
          </div>
        </nav>

        {/* Collapse toggle + user footer */}
        <div className="shrink-0 border-t border-white/10 p-3">
          <button
            type="button"
            onClick={() => setCollapsed((prev) => !prev)}
            aria-label={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
            title={collapsed ? 'Expand sidebar' : 'Collapse sidebar'}
            className="mb-2 hidden w-full items-center justify-center gap-2 rounded-lg border border-white/10 bg-white/5 px-2.5 py-1.5 text-xs font-medium text-slate-300 transition hover:bg-white/10 hover:text-white lg:flex"
          >
            {collapsed ? (
              <ChevronRight className="h-3.5 w-3.5" />
            ) : (
              <>
                <ChevronLeft className="h-3.5 w-3.5" />
                <span>Collapse Sidebar</span>
              </>
            )}
          </button>

          <button
            type="button"
            onClick={handleSignOut}
            className={cn(
              'flex w-full items-center gap-2.5 rounded-lg px-2.5 py-2 text-xs font-medium text-slate-300 transition hover:bg-red-500/15 hover:text-red-200',
              collapsed && 'justify-center px-0',
            )}
            title={isPreviewMode ? 'Exit Preview Mode' : 'Sign Out'}
          >
            <LogOut className="h-4 w-4 shrink-0" />
            {!collapsed && <span>{isPreviewMode ? 'Exit Preview Mode' : 'Sign Out'}</span>}
          </button>
        </div>
      </aside>

      {/* Main Content */}
      <div className="flex min-w-0 flex-1 flex-col">
        {/* Top Bar */}
        <header className="sticky top-0 z-20 flex h-16 items-center justify-between border-b border-white/10 bg-plaz-navy-950/80 px-4 backdrop-blur-md sm:px-6">
          <div className="flex items-center gap-3">
            <button
              type="button"
              onClick={() => setMobileOpen(true)}
              aria-label="Open navigation menu"
              className="rounded-lg border border-white/10 bg-white/5 p-2 text-slate-200 hover:bg-white/10 lg:hidden"
            >
              <Menu className="h-4 w-4" />
            </button>
            <div className="hidden items-center gap-2 text-xs text-slate-300 sm:flex">
              <ShieldCheck className="h-4 w-4 text-sky-400" />
              <span>Phase 1 Foundation</span>
              <span className="text-slate-600">•</span>
              <span className="text-slate-400">Supabase Cloud Target (No Local Docker)</span>
            </div>
          </div>

          <div className="flex items-center gap-2">
            {isPreviewMode ? (
              <span className="rounded-full border border-amber-400/35 bg-amber-500/15 px-3 py-1 text-[11px] font-semibold text-amber-200">
                DEV UI Preview • No Live Data
              </span>
            ) : (
              <>
                <NotificationBell disabled={isPreviewMode} />
                {userRoles[0] && (
                  <span
                    data-testid="admin-role-badge"
                    className="hidden rounded-full border border-sky-400/30 bg-sky-500/10 px-2.5 py-1 text-[10px] font-semibold uppercase tracking-wide text-sky-200 sm:inline-flex"
                  >
                    {userRoles[0].replace(/_/g, ' ')}
                  </span>
                )}
                <span className="rounded-full border border-emerald-400/30 bg-emerald-500/10 px-3 py-1 text-[11px] font-medium text-emerald-200">
                  {userEmail ?? 'Authenticated Admin'}
                </span>
              </>
            )}
          </div>
        </header>

        <main className="mx-auto w-full max-w-7xl flex-1 px-4 py-6 sm:px-6 lg:px-8">
          {children}
        </main>
      </div>
    </div>
  );
}

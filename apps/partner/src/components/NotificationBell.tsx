'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Bell, CheckCheck, RefreshCw } from 'lucide-react';
import {
  NOTIFICATION_CATEGORY_LABELS,
  countUnreadNotifications,
  createBrowserSupabaseClient,
  fetchNotificationsForRole,
  isSupabaseConfigured,
  markAllNotificationsRead,
  markNotificationRead,
  type NotificationItemView,
} from '@plaz/api';

export function NotificationBell() {
  const [authResolved, setAuthResolved] = useState(false);
  const [isAuthenticated, setIsAuthenticated] = useState(false);
  const [open, setOpen] = useState(false);
  const [items, setItems] = useState<NotificationItemView[]>([]);
  const [unreadCount, setUnreadCount] = useState(0);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [markingAll, setMarkingAll] = useState(false);

  const load = useCallback(async () => {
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
    const { data: userData, error: userErr } = await supabase.auth.getUser();
    if (userErr || !userData.user) {
      setIsAuthenticated(false);
      setAuthResolved(true);
      setItems([]);
      setUnreadCount(0);
      setOpen(false);
      return;
    }
    setIsAuthenticated(true);
    setAuthResolved(true);
    setLoading(true);
    setError(null);
    const res = await fetchNotificationsForRole(supabase, 'partner', 30);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to load notifications.');
    } else {
      setItems(res.data.items);
      setUnreadCount(res.data.unreadCount);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    let active = true;
    void load();
    const timer = setInterval(() => {
      if (document.visibilityState === 'visible') {
        void load();
      }
    }, 60_000);

    const supabase = isSupabaseConfigured() ? createBrowserSupabaseClient() : null;
    const subscription = supabase
      ? supabase.auth.onAuthStateChange((_event, session) => {
          if (!active) return;
          if (!session?.user) {
            setIsAuthenticated(false);
            setAuthResolved(true);
            setItems([]);
            setUnreadCount(0);
            setOpen(false);
            setError(null);
          } else {
            setIsAuthenticated(true);
            setAuthResolved(true);
            void load();
          }
        }).data.subscription
      : null;

    return () => {
      active = false;
      clearInterval(timer);
      subscription?.unsubscribe();
    };
  }, [load]);

  async function handleMarkRead(id: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await markNotificationRead(supabase, id);
    if (res.error || !res.data) {
      setError(res.error ?? 'Could not mark notification read.');
      return;
    }
    const next = items.map((item) =>
      item.id === id ? { ...item, read_at: res.data!.readAt } : item,
    );
    setItems(next);
    setUnreadCount(countUnreadNotifications(next));
  }

  async function handleMarkAllRead() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase || unreadCount === 0) return;
    setMarkingAll(true);
    const res = await markAllNotificationsRead(supabase);
    if (res.error || !res.data) {
      setError(res.error ?? 'Could not mark all read.');
    } else {
      const next = items.map((item) =>
        item.read_at ? item : { ...item, read_at: res.data!.readAt },
      );
      setItems(next);
      setUnreadCount(0);
    }
    setMarkingAll(false);
  }

  if (!authResolved || !isAuthenticated) return null;

  return (
    <div className="relative">
      <button
        type="button"
        aria-label="Partner notifications"
        onClick={() => {
          const next = !open;
          setOpen(next);
          if (next) void load();
        }}
        className="relative inline-flex h-8 w-8 items-center justify-center rounded-lg border border-white/15 bg-white/5 text-slate-200 hover:bg-white/10"
      >
        <Bell className="h-3.5 w-3.5" />
        {unreadCount > 0 && (
          <span className="absolute -right-1 -top-1 inline-flex min-w-[16px] items-center justify-center rounded-full bg-amber-500 px-1 text-[9px] font-bold text-white">
            {unreadCount > 99 ? '99+' : unreadCount}
          </span>
        )}
      </button>

      {open && (
        <div className="absolute right-0 z-50 mt-2 w-80 max-w-[90vw] rounded-xl border border-white/15 bg-plaz-navy-900 p-3 shadow-2xl">
          <div className="mb-2 flex items-center justify-between border-b border-white/10 pb-2">
            <span className="text-xs font-semibold text-white">
              Notifications ({unreadCount} unread)
            </span>
            <div className="flex items-center gap-1.5">
              <button
                type="button"
                aria-label="Refresh notifications"
                onClick={() => void load()}
                className="rounded p-1 text-slate-300 hover:bg-white/10"
              >
                <RefreshCw className={`h-3.5 w-3.5 ${loading ? 'animate-spin' : ''}`} />
              </button>
              <button
                type="button"
                disabled={markingAll || unreadCount === 0}
                onClick={() => void handleMarkAllRead()}
                className="inline-flex items-center gap-1 rounded px-2 py-0.5 text-[11px] font-medium text-amber-300 hover:bg-white/10 disabled:opacity-40"
              >
                <CheckCheck className="h-3.5 w-3.5" />
                Mark all
              </button>
            </div>
          </div>

          {error && <p className="mb-2 text-[11px] text-rose-300">{error}</p>}

          <div className="max-h-72 space-y-2 overflow-y-auto">
            {loading && items.length === 0 && (
              <p className="py-4 text-center text-xs text-slate-400">Loading notifications...</p>
            )}
            {!loading && items.length === 0 && !error && (
              <p className="py-4 text-center text-xs text-slate-400">No notifications yet.</p>
            )}
            {items.map((item) => (
              <div
                key={item.id}
                className={`rounded-lg border p-2.5 text-xs ${
                  item.read_at
                    ? 'border-white/10 bg-white/[0.02] text-slate-300'
                    : 'border-amber-400/35 bg-amber-500/10 text-white'
                }`}
              >
                <div className="mb-1 flex items-center justify-between gap-2">
                  <span className="rounded-full border border-white/15 bg-white/5 px-1.5 py-0.5 text-[9px] font-semibold uppercase tracking-wide text-amber-200">
                    {NOTIFICATION_CATEGORY_LABELS[item.category]}
                  </span>
                  {!item.read_at && (
                    <button
                      type="button"
                      onClick={() => void handleMarkRead(item.id)}
                      className="text-[10px] font-semibold text-amber-300 hover:underline"
                    >
                      Mark read
                    </button>
                  )}
                </div>
                <p className="font-semibold">{item.title}</p>
                <p className="mt-0.5 text-[11px] text-slate-300">{item.body}</p>
                <div className="mt-1.5 flex items-center justify-between text-[10px] text-slate-400">
                  <span>{new Date(item.created_at).toLocaleString()}</span>
                  {item.deepLink && (
                    <Link
                      href={item.deepLink}
                      onClick={() => setOpen(false)}
                      className="font-semibold text-amber-300 hover:underline"
                    >
                      Open
                    </Link>
                  )}
                </div>
              </div>
            ))}
          </div>
        </div>
      )}
    </div>
  );
}

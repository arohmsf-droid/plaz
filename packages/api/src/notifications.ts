import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult, NotificationRow } from './marketplace';

export type NotificationCategory =
  | 'order'
  | 'fulfilment'
  | 'delivery'
  | 'inventory'
  | 'product_review'
  | 'seller_review'
  | 'partner_review'
  | 'complaint'
  | 'reconciliation'
  | 'security'
  | 'account';

export type NotificationAppRole = 'admin' | 'seller' | 'customer' | 'partner' | 'delivery';

export interface NotificationItemView extends NotificationRow {
  category: NotificationCategory;
  eventType: string | null;
  deepLink: string | null;
}

export const NOTIFICATION_CATEGORY_LABELS: Record<NotificationCategory, string> = {
  order: 'Order',
  fulfilment: 'Fulfilment',
  delivery: 'Delivery',
  inventory: 'Inventory',
  product_review: 'Product Review',
  seller_review: 'Seller Review',
  partner_review: 'Partner Review',
  complaint: 'Complaint',
  reconciliation: 'Reconciliation',
  security: 'Security',
  account: 'Account',
};

const ROLE_ALLOWED_LINK_PREFIXES: Record<NotificationAppRole, string[]> = {
  admin: ['/admin'],
  seller: ['/seller'],
  customer: ['/orders', '/products', '/cart'],
  partner: ['/', '/scan', '/hubs', '/pod', '/earnings', '/incidents'],
  delivery: ['home', 'pickups', 'hubs', 'pod', 'history', 'profile'],
};

/**
 * Future-ready external provider contract.
 * Push, Email, SMS, and WhatsApp remain DISABLED in F12.7.
 */
export interface ExternalNotificationProvider {
  readonly channel: 'push' | 'email' | 'sms' | 'whatsapp';
  readonly enabled: boolean;
  send(payload: {
    userId: string;
    title: string;
    body: string;
    idempotencyKey?: string;
  }): Promise<{ ok: boolean; error?: string }>;
}

export const DISABLED_EXTERNAL_PROVIDERS: ReadonlyArray<ExternalNotificationProvider> = [
  {
    channel: 'push',
    enabled: false,
    async send() {
      return { ok: false, error: 'Push notifications are disabled (INFRA-03 deferred).' };
    },
  },
  {
    channel: 'email',
    enabled: false,
    async send() {
      return { ok: false, error: 'Email notifications are disabled (INFRA-03 deferred).' };
    },
  },
  {
    channel: 'sms',
    enabled: false,
    async send() {
      return { ok: false, error: 'SMS notifications are disabled (INFRA-03 deferred).' };
    },
  },
  {
    channel: 'whatsapp',
    enabled: false,
    async send() {
      return { ok: false, error: 'WhatsApp notifications are disabled (INFRA-03 deferred).' };
    },
  },
];

export function countUnreadNotifications(items: ReadonlyArray<{ read_at: string | null }>): number {
  let count = 0;
  for (const item of items) {
    if (!item.read_at) count += 1;
  }
  return count;
}

export function inferNotificationCategory(item: {
  title: string;
  body: string;
  data_json?: Record<string, unknown> | null;
}): NotificationCategory {
  const rawCat = item.data_json?.category;
  if (typeof rawCat === 'string' && rawCat in NOTIFICATION_CATEGORY_LABELS) {
    return rawCat as NotificationCategory;
  }
  const text = `${item.title} ${item.body}`.toLowerCase();
  if (/reconciliation|mismatch|settlement|late capture/.test(text)) return 'reconciliation';
  if (/complaint|ticket/.test(text)) return 'complaint';
  if (/partner|dp-/.test(text)) return 'partner_review';
  if (/product|catalog/.test(text)) return 'product_review';
  if (/seller|kyc/.test(text)) return 'seller_review';
  if (/stock|inventory|batch/.test(text)) return 'inventory';
  if (/fulfilment|accept|reject|revision/.test(text)) return 'fulfilment';
  if (/shipment|delivery|pickup|hub|pod|out for delivery|exception/.test(text)) return 'delivery';
  if (/security|alert|login|suspended/.test(text)) return 'security';
  if (/order/.test(text)) return 'order';
  return 'account';
}

/**
 * Validates deep links against a strict per-role allowlist.
 * Blocks open redirects, javascript:/data: URIs, and cross-role routes.
 */
export function resolveSafeDeepLink(
  role: NotificationAppRole,
  rawLink: unknown,
): string | null {
  if (typeof rawLink !== 'string') return null;
  const trimmed = rawLink.trim();
  if (!trimmed) return null;
  if (/^(javascript:|data:|vbscript:|https?:|\/\/)/i.test(trimmed)) {
    return null;
  }
  const allowed = ROLE_ALLOWED_LINK_PREFIXES[role];
  if (role === 'delivery') {
    return allowed.includes(trimmed) ? trimmed : null;
  }
  if (!trimmed.startsWith('/')) return null;
  const basePath = trimmed.split(/[?#]/)[0] ?? '';
  if (role === 'customer') {
    if (basePath === '/orders' || basePath === '/cart') return trimmed;
    if (/^\/products\/[a-zA-Z0-9_-]+$/.test(basePath)) return trimmed;
    return null;
  }
  if (role === 'partner') {
    return allowed.some((p) => (p === '/' ? basePath === '/' : basePath === p || basePath.startsWith(`${p}/`)))
      ? trimmed
      : null;
  }
  return allowed.some((p) => basePath === p || basePath.startsWith(`${p}/`)) ? trimmed : null;
}

export function mapNotificationView(
  row: NotificationRow,
  role: NotificationAppRole,
): NotificationItemView {
  const data = row.data_json ?? {};
  const rawEventType = data.event_type;
  return {
    ...row,
    category: inferNotificationCategory(row),
    eventType: typeof rawEventType === 'string' ? rawEventType : null,
    deepLink: resolveSafeDeepLink(role, data.deep_link),
  };
}

/**
 * Compatibility-safe notification loader: selects only base 00004 columns
 * so it works identically on Staging (00040) and after migration 00045.
 */
export async function fetchNotificationsForRole(
  supabase: SupabaseClient,
  role: NotificationAppRole,
  limit = 40,
): Promise<ApiResult<{ items: NotificationItemView[]; unreadCount: number }>> {
  const safeLimit = Math.max(1, Math.min(100, Math.floor(limit)));
  const { data, error } = await supabase
    .from('notifications')
    .select('id,channel,title,body,data_json,read_at,created_at')
    .order('created_at', { ascending: false })
    .limit(safeLimit);

  if (error) return { data: null, error: error.message };
  const rows = (data ?? []) as NotificationRow[];
  const items = rows.map((r) => mapNotificationView(r, role));
  return {
    data: { items, unreadCount: countUnreadNotifications(items) },
    error: null,
  };
}

/**
 * Marks all unread notifications belonging to the authenticated user as read.
 * Uses migration 00045 RPC when available; falls back safely to updating ONLY
 * `read_at` under RLS policy `notifications_mark_read` + 00014 column guard.
 */
export async function markAllNotificationsRead(
  supabase: SupabaseClient,
): Promise<ApiResult<{ updatedCount: number; readAt: string }>> {
  const { data: rpcData, error: rpcErr } = await supabase.rpc('mark_all_notifications_read');
  if (!rpcErr && rpcData && typeof rpcData === 'object') {
    const res = rpcData as { updated_count?: number; read_at?: string };
    return {
      data: {
        updatedCount: Number(res.updated_count ?? 0),
        readAt: res.read_at ?? new Date().toISOString(),
      },
      error: null,
    };
  }

  const missingRpc =
    rpcErr &&
    (rpcErr.code === 'PGRST202' ||
      rpcErr.code === '42883' ||
      /could not find the function.*mark_all_notifications_read|does not exist/i.test(rpcErr.message));

  if (!missingRpc && rpcErr) {
    return { data: null, error: rpcErr.message };
  }

  const { data: userRes, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userRes.user) {
    return { data: null, error: userErr?.message ?? 'Authentication required.' };
  }

  const readAt = new Date().toISOString();
  const { error: updErr, count } = await supabase
    .from('notifications')
    .update({ read_at: readAt }, { count: 'exact' })
    .eq('user_id', userRes.user.id)
    .is('read_at', null);

  if (updErr) return { data: null, error: updErr.message };
  return { data: { updatedCount: count ?? 0, readAt }, error: null };
}

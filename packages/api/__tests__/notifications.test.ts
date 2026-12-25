import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  DISABLED_EXTERNAL_PROVIDERS,
  countUnreadNotifications,
  fetchNotificationsForRole,
  inferNotificationCategory,
  mapNotificationView,
  markAllNotificationsRead,
  resolveSafeDeepLink,
} from '../src/notifications';

describe('F12.7 shared notifications module', () => {
  it('counts unread notifications accurately', () => {
    expect(
      countUnreadNotifications([
        { read_at: null },
        { read_at: '2026-12-25T01:00:00Z' },
        { read_at: null },
      ]),
    ).toBe(2);
    expect(countUnreadNotifications([])).toBe(0);
  });

  it('infers categories from metadata and fallback text', () => {
    expect(
      inferNotificationCategory({
        title: 'Any title',
        body: 'Any body',
        data_json: { category: 'partner_review' },
      }),
    ).toBe('partner_review');
    expect(
      inferNotificationCategory({
        title: 'Reconciliation exception raised',
        body: 'Type: amount mismatch',
      }),
    ).toBe('reconciliation');
    expect(
      inferNotificationCategory({
        title: 'Low stock alert',
        body: 'Available stock dropped to 2 unit(s)',
      }),
    ).toBe('inventory');
    expect(
      inferNotificationCategory({
        title: 'New order awaiting response',
        body: 'Please accept fulfilment request',
      }),
    ).toBe('fulfilment');
    expect(
      inferNotificationCategory({
        title: 'Complaint received',
        body: 'Ticket CMP-1001 opened',
      }),
    ).toBe('complaint');
  });

  it('enforces strict per-role deep-link allowlists and blocks open redirects', () => {
    expect(resolveSafeDeepLink('admin', '/admin/sellers')).toBe('/admin/sellers');
    expect(resolveSafeDeepLink('admin', '/seller/products')).toBeNull();
    expect(resolveSafeDeepLink('seller', '/seller/acceptance')).toBe('/seller/acceptance');
    expect(resolveSafeDeepLink('seller', '/admin/finance')).toBeNull();
    expect(resolveSafeDeepLink('customer', '/orders')).toBe('/orders');
    expect(resolveSafeDeepLink('customer', '/cart')).toBe('/cart');
    expect(resolveSafeDeepLink('customer', '/products/prod_123-abc')).toBe('/products/prod_123-abc');
    expect(resolveSafeDeepLink('customer', '/products')).toBeNull();
    expect(resolveSafeDeepLink('customer', '/orders/12345')).toBeNull();
    expect(resolveSafeDeepLink('customer', '/cart/extra')).toBeNull();
    expect(resolveSafeDeepLink('customer', 'https://evil.example/phish')).toBeNull();
    expect(resolveSafeDeepLink('customer', 'javascript:alert(1)')).toBeNull();
    expect(resolveSafeDeepLink('customer', '//evil.example/x')).toBeNull();
    expect(resolveSafeDeepLink('partner', '/')).toBe('/');
    expect(resolveSafeDeepLink('partner', '/scan')).toBe('/scan');
    expect(resolveSafeDeepLink('partner', '/admin')).toBeNull();
    expect(resolveSafeDeepLink('delivery', 'pickups')).toBe('pickups');
    expect(resolveSafeDeepLink('delivery', 'pod')).toBe('pod');
    expect(resolveSafeDeepLink('delivery', '/admin')).toBeNull();
  });

  it('maps notification rows with safe deep links', () => {
    const view = mapNotificationView(
      {
        id: 'n1',
        channel: 'in_app',
        title: 'Product review updated',
        body: 'Approved',
        data_json: {
          category: 'product_review',
          event_type: 'product.review_status_changed',
          deep_link: '/seller/products',
        },
        read_at: null,
        created_at: '2026-12-25T01:00:00Z',
      },
      'seller',
    );
    expect(view.category).toBe('product_review');
    expect(view.eventType).toBe('product.review_status_changed');
    expect(view.deepLink).toBe('/seller/products');

    // Cross-role link stripped automatically for customer
    const customerView = mapNotificationView(
      {
        id: 'n2',
        channel: 'in_app',
        title: 'Alert',
        body: 'Body',
        data_json: { deep_link: '/admin/users' },
        read_at: null,
        created_at: '2026-12-25T01:00:00Z',
      },
      'customer',
    );
    expect(customerView.deepLink).toBeNull();
  });

  it('fetches base-compatible notifications and computes unread count', async () => {
    const mockClient = {
      from: vi.fn(() => ({
        select: vi.fn(() => ({
          order: vi.fn(() => ({
            limit: vi.fn(async () => ({
              data: [
                {
                  id: 'n1',
                  channel: 'in_app',
                  title: 'Order placed',
                  body: 'Your order is confirmed',
                  data_json: { deep_link: '/orders' },
                  read_at: null,
                  created_at: '2026-12-25T01:00:00Z',
                },
                {
                  id: 'n2',
                  channel: 'in_app',
                  title: 'Order delivered',
                  body: 'Delivered successfully',
                  data_json: { deep_link: '/orders' },
                  read_at: '2026-12-25T02:00:00Z',
                  created_at: '2026-12-25T01:30:00Z',
                },
              ],
              error: null,
            })),
          })),
        })),
      })),
    } as unknown as SupabaseClient;

    const res = await fetchNotificationsForRole(mockClient, 'customer', 20);
    expect(res.error).toBeNull();
    expect(res.data?.items).toHaveLength(2);
    expect(res.data?.unreadCount).toBe(1);
    expect(res.data?.items[0].deepLink).toBe('/orders');
  });

  it('markAllNotificationsRead uses RPC when available and falls back safely when missing', async () => {
    const rpcOk = {
      rpc: vi.fn(async () => ({
        data: { ok: true, updated_count: 3, read_at: '2026-12-25T03:00:00Z' },
        error: null,
      })),
    } as unknown as SupabaseClient;
    const res1 = await markAllNotificationsRead(rpcOk);
    expect(res1.error).toBeNull();
    expect(res1.data?.updatedCount).toBe(3);

    const updateSpy = vi.fn(() => ({
      eq: vi.fn(() => ({
        is: vi.fn(async () => ({ error: null, count: 2 })),
      })),
    }));
    const rpcMissing = {
      rpc: vi.fn(async () => ({
        data: null,
        error: { code: 'PGRST202', message: 'Could not find the function mark_all_notifications_read' },
      })),
      auth: {
        getUser: vi.fn(async () => ({ data: { user: { id: 'u-123' } }, error: null })),
      },
      from: vi.fn(() => ({ update: updateSpy })),
    } as unknown as SupabaseClient;
    const res2 = await markAllNotificationsRead(rpcMissing);
    expect(res2.error).toBeNull();
    expect(res2.data?.updatedCount).toBe(2);
    expect(updateSpy).toHaveBeenCalledTimes(1);
  });

  it('keeps all external notification providers disabled in F12.7', async () => {
    expect(DISABLED_EXTERNAL_PROVIDERS.map((p) => p.channel)).toEqual([
      'push',
      'email',
      'sms',
      'whatsapp',
    ]);
    for (const provider of DISABLED_EXTERNAL_PROVIDERS) {
      expect(provider.enabled).toBe(false);
      const result = await provider.send({ userId: 'u1', title: 'T', body: 'B' });
      expect(result.ok).toBe(false);
    }
  });
});

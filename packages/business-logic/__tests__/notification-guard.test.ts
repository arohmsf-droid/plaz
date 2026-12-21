import { describe, expect, it } from 'vitest';

interface NotificationRow {
  id: string;
  user_id: string;
  channel: 'in_app' | 'email' | 'sms' | 'push';
  title: string;
  body: string;
  data_json: Record<string, unknown>;
  read_at: string | null;
  sent_at: string | null;
  created_at: string;
}

/**
 * Mirrors public.guard_notification_update_columns() from Migration 00014.
 * Note: Unit verification only — live PostgreSQL trigger execution awaits Supabase Cloud.
 */
function simulateNotificationUpdateGuard(
  oldRow: NotificationRow,
  newRow: NotificationRow,
  ctx: { authUid: string | null; isAdmin: boolean },
): NotificationRow {
  if (ctx.authUid !== null && !ctx.isAdmin) {
    const protectedChanged =
      newRow.id !== oldRow.id ||
      newRow.user_id !== oldRow.user_id ||
      newRow.channel !== oldRow.channel ||
      newRow.title !== oldRow.title ||
      newRow.body !== oldRow.body ||
      JSON.stringify(newRow.data_json) !== JSON.stringify(oldRow.data_json) ||
      newRow.sent_at !== oldRow.sent_at ||
      newRow.created_at !== oldRow.created_at;

    if (protectedChanged) {
      throw new Error('Users may only update read_at on their own notifications.');
    }
  }
  return newRow;
}

const baseRow: NotificationRow = {
  id: 'notif-1',
  user_id: 'user-1',
  channel: 'in_app',
  title: 'Order confirmed',
  body: 'Your dated offer order is confirmed.',
  data_json: { orderId: 'ord-1' },
  read_at: null,
  sent_at: '2026-12-21T10:00:00Z',
  created_at: '2026-12-21T10:00:00Z',
};

describe('Migration 00014 notification update guard', () => {
  it('allows non-admin owner to update only read_at', () => {
    const updated = simulateNotificationUpdateGuard(
      baseRow,
      { ...baseRow, read_at: '2026-12-21T12:00:00Z' },
      { authUid: 'user-1', isAdmin: false },
    );
    expect(updated.read_at).toBe('2026-12-21T12:00:00Z');
  });

  it('rejects non-admin changes to title, body, channel, data_json, user_id, sent_at, created_at, or id', () => {
    const mutations: Array<Partial<NotificationRow>> = [
      { title: 'Tampered' },
      { body: 'Tampered body' },
      { channel: 'sms' },
      { data_json: { orderId: 'ord-hacked' } },
      { user_id: 'user-2' },
      { sent_at: '2026-12-22T00:00:00Z' },
      { created_at: '2026-12-22T00:00:00Z' },
      { id: 'notif-2' },
    ];

    for (const patch of mutations) {
      expect(() =>
        simulateNotificationUpdateGuard(
          baseRow,
          { ...baseRow, ...patch, read_at: '2026-12-21T12:00:00Z' },
          { authUid: 'user-1', isAdmin: false },
        ),
      ).toThrow('Users may only update read_at');
    }
  });

  it('preserves admin and service-role (authUid = null) updates', () => {
    const adminUpdated = simulateNotificationUpdateGuard(
      baseRow,
      { ...baseRow, title: 'Admin correction', sent_at: '2026-12-21T10:05:00Z' },
      { authUid: 'admin-1', isAdmin: true },
    );
    expect(adminUpdated.title).toBe('Admin correction');

    const svcUpdated = simulateNotificationUpdateGuard(
      baseRow,
      { ...baseRow, sent_at: '2026-12-21T10:01:00Z' },
      { authUid: null, isAdmin: false },
    );
    expect(svcUpdated.sent_at).toBe('2026-12-21T10:01:00Z');
  });
});

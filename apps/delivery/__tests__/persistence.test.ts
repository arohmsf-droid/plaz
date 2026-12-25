import { describe, expect, it, vi } from 'vitest';

vi.mock('expo-secure-store', () => ({
  getItemAsync: vi.fn(async () => null),
  setItemAsync: vi.fn(async () => undefined),
  deleteItemAsync: vi.fn(async () => undefined),
}));

vi.mock('@react-native-async-storage/async-storage', () => ({
  default: {
    getItem: vi.fn(async () => null),
    setItem: vi.fn(async () => undefined),
    removeItem: vi.fn(async () => undefined),
  },
}));

import { createSecureAuthStorage, type SecureKeyValueStore } from '../src/lib/secureStorage';
import {
  CURRENT_QUEUE_SCHEMA_VERSION,
  OFFLINE_QUEUE_STORAGE_KEY,
  buildOfflineActionItem,
  createOfflineQueueStorage,
  isEligibleForRetry,
  isOfflineActionExpired,
  isTransientRetryableError,
  partitionQueueForPartner,
  type AsyncKeyValueAdapter,
} from '../src/lib/offlineQueueStorage';
import { canSafelyRetryOfflineAction, isAuthSessionExpiredError } from '../src/lib/operations';

function makeMemorySecureStore(): SecureKeyValueStore & { map: Map<string, string> } {
  const map = new Map<string, string>();
  return {
    map,
    async getItemAsync(key) {
      return map.get(key) ?? null;
    },
    async setItemAsync(key, value) {
      map.set(key, value);
    },
    async deleteItemAsync(key) {
      map.delete(key);
    },
  };
}

function makeMemoryAsyncAdapter(): AsyncKeyValueAdapter & { map: Map<string, string> } {
  const map = new Map<string, string>();
  return {
    map,
    async getItem(key) {
      return map.get(key) ?? null;
    },
    async setItem(key, value) {
      map.set(key, value);
    },
    async removeItem(key) {
      map.delete(key);
    },
  };
}

describe('F12.6B authentication SecureStore persistence (T01–T09)', () => {
  it('T01–T03: stores, retrieves, and removes session values (including chunked >1800B payloads)', async () => {
    const backing = makeMemorySecureStore();
    const adapter = createSecureAuthStorage(backing);

    await adapter.setItem('sb-session', 'small-session-json');
    expect(await adapter.getItem('sb-session')).toBe('small-session-json');
    await adapter.removeItem('sb-session');
    expect(await adapter.getItem('sb-session')).toBeNull();

    // Large Supabase JWT payload exceeding Android Keystore 2KB single-value limit
    const largePayload = JSON.stringify({ access_token: 'a'.repeat(2400), refresh_token: 'b'.repeat(400) });
    await adapter.setItem('sb-large', largePayload);
    expect(await adapter.getItem('sb-large')).toBe(largePayload);
    await adapter.removeItem('sb-large');
    expect(await adapter.getItem('sb-large')).toBeNull();
    expect(backing.map.size).toBe(0);
  });

  it('T04–T05: restores session across simulated restart and clears on logout', async () => {
    const backing = makeMemorySecureStore();
    const sessionJson = JSON.stringify({ user: { id: 'u1' }, expires_at: 9999999999 });

    // Process 1: login persists
    await createSecureAuthStorage(backing).setItem('sb-auth', sessionJson);

    // Process 2 (simulated restart): new adapter instance reads persisted session
    const restartedAdapter = createSecureAuthStorage(backing);
    expect(await restartedAdapter.getItem('sb-auth')).toBe(sessionJson);

    // Logout removes persisted session
    await restartedAdapter.removeItem('sb-auth');
    expect(await createSecureAuthStorage(backing).getItem('sb-auth')).toBeNull();
  });

  it('T06–T07: classifies expired and revoked sessions safely', () => {
    expect(isAuthSessionExpiredError('JWT expired')).toBe(true);
    expect(isAuthSessionExpiredError('Invalid JWT')).toBe(true);
    expect(isAuthSessionExpiredError('refresh token not found')).toBe(true);
    expect(isAuthSessionExpiredError('401 Unauthorized')).toBe(true);
    expect(isAuthSessionExpiredError('permission denied for table')).toBe(false);
  });

  it('T08: fails closed to null on storage read failure or missing chunk', async () => {
    const failingStore: SecureKeyValueStore = {
      async getItemAsync() {
        throw new Error('keystore secret-leak-check');
      },
      async setItemAsync() {},
      async deleteItemAsync() {},
    };
    expect(await createSecureAuthStorage(failingStore).getItem('sb-auth')).toBeNull();

    const backing = makeMemorySecureStore();
    const adapter = createSecureAuthStorage(backing);
    await adapter.setItem('sb-chunked', 'x'.repeat(2500));
    backing.map.delete('sb-chunked__chunk_1'); // Simulate corrupted partial write
    expect(await adapter.getItem('sb-chunked')).toBeNull();
  });

  it('T09: throws generic error without leaking token contents on write failure', async () => {
    const failingWrite: SecureKeyValueStore = {
      async getItemAsync() {
        return null;
      },
      async setItemAsync() {
        throw new Error('disk error with raw-token-value');
      },
      async deleteItemAsync() {},
    };
    await expect(
      createSecureAuthStorage(failingWrite).setItem('sb-auth', 'raw-token-value'),
    ).rejects.toThrow('Secure authentication storage write failed.');
  });
});

describe('F12.6B durable offline queue persistence (T10–T25)', () => {
  const NOW = Date.parse('2026-12-25T01:00:00.000Z');

  it('T10–T11: persists and restores queue across simulated restart', async () => {
    const backing = makeMemoryAsyncAdapter();
    const item = buildOfflineActionItem({
      id: 'act-1',
      kind: 'assignment_status',
      targetId: 'assign-1',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'user-1',
      partnerId: 'partner-1',
      nowMs: NOW,
    });

    const w = await createOfflineQueueStorage(backing).save([item]);
    expect(w.ok).toBe(true);

    // Simulated restart: new storage instance
    const loaded = await createOfflineQueueStorage(backing).load(NOW + 1000);
    expect(loaded.ok).toBe(true);
    expect(loaded.items).toHaveLength(1);
    expect(loaded.items[0].idempotencyKey).toBe('assignment_status:assign-1:assigned:accepted');
    expect(loaded.items[0].schemaVersion).toBe(CURRENT_QUEUE_SCHEMA_VERSION);
  });

  it('T12: migrates legacy v0 bare-array queue records to v1', async () => {
    const backing = makeMemoryAsyncAdapter();
    backing.map.set(
      OFFLINE_QUEUE_STORAGE_KEY,
      JSON.stringify([
        {
          id: 'legacy-1',
          kind: 'assignment_status',
          targetId: 'assign-9',
          expectedFromStatus: 'assigned',
          nextStatus: 'accepted',
          queuedAt: '2026-12-25T00:50:00.000Z',
        },
      ]),
    );
    const loaded = await createOfflineQueueStorage(backing).load(NOW);
    expect(loaded.ok).toBe(true);
    expect(loaded.migrated).toBe(true);
    expect(loaded.items[0].schemaVersion).toBe(1);
    expect(loaded.items[0].idempotencyKey).toBe('assignment_status:assign-9:assigned:accepted');
  });

  it('T13: rejects terminal transitions, forbidden sensitive keys, and duplicate idempotency keys', async () => {
    const backing = makeMemoryAsyncAdapter();
    backing.map.set(
      OFFLINE_QUEUE_STORAGE_KEY,
      JSON.stringify({
        schemaVersion: 1,
        items: [
          // Forbidden terminal status
          {
            id: 'bad-terminal',
            kind: 'shipment_status',
            targetId: 's1',
            expectedFromStatus: 'out_for_delivery',
            nextStatus: 'delivered',
            queuedAt: '2026-12-25T00:55:00.000Z',
          },
          // Forbidden sensitive field
          {
            id: 'bad-secret',
            kind: 'assignment_status',
            targetId: 'a1',
            expectedFromStatus: 'assigned',
            nextStatus: 'accepted',
            queuedAt: '2026-12-25T00:55:00.000Z',
            access_token: 'must-not-persist',
          },
          // Valid record
          {
            id: 'good-1',
            kind: 'assignment_status',
            targetId: 'a2',
            expectedFromStatus: 'assigned',
            nextStatus: 'accepted',
            queuedAt: '2026-12-25T00:55:00.000Z',
          },
          // Duplicate idempotencyKey
          {
            id: 'dup-1',
            kind: 'assignment_status',
            targetId: 'a2',
            expectedFromStatus: 'assigned',
            nextStatus: 'accepted',
            queuedAt: '2026-12-25T00:56:00.000Z',
          },
        ],
      }),
    );
    const loaded = await createOfflineQueueStorage(backing).load(NOW);
    expect(loaded.ok).toBe(true);
    expect(loaded.items).toHaveLength(1);
    expect(loaded.items[0].id).toBe('good-1');
    expect(loaded.rejectedCount).toBe(3);
  });

  it('T14–T15: fails closed on corrupted JSON, unsupported future schema, and read failure', async () => {
    const backing = makeMemoryAsyncAdapter();
    backing.map.set(OFFLINE_QUEUE_STORAGE_KEY, '{corrupt json');
    expect((await createOfflineQueueStorage(backing).load(NOW)).ok).toBe(false);

    backing.map.set(
      OFFLINE_QUEUE_STORAGE_KEY,
      JSON.stringify({ schemaVersion: 99, items: [] }),
    );
    expect((await createOfflineQueueStorage(backing).load(NOW)).ok).toBe(false);

    const errAdapter: AsyncKeyValueAdapter = {
      async getItem() {
        throw new Error('storage read failed');
      },
      async setItem() {},
      async removeItem() {},
    };
    expect((await createOfflineQueueStorage(errAdapter).load(NOW)).ok).toBe(false);
  });

  it('T16–T24: enforces expiry, retry cap, ownership mismatch, inactive partner, and state drift', () => {
    const item = buildOfflineActionItem({
      id: 'act-2',
      kind: 'assignment_status',
      targetId: 'assign-2',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      ttlMs: 60_000,
      nowMs: NOW,
    });

    // T20: expiry
    expect(isOfflineActionExpired(item, NOW + 10_000)).toBe(false);
    expect(isOfflineActionExpired(item, NOW + 120_000)).toBe(true);
    expect(
      canSafelyRetryOfflineAction(item, 'assigned', { nowMs: NOW + 120_000 }).allowed,
    ).toBe(false);

    // T21: suspended/pending partner
    expect(
      canSafelyRetryOfflineAction(item, 'assigned', { partnerStatus: 'pending', nowMs: NOW }).allowed,
    ).toBe(false);
    expect(
      canSafelyRetryOfflineAction(item, 'assigned', { partnerStatus: 'suspended', nowMs: NOW }).allowed,
    ).toBe(false);

    // T22: partner identity mismatch & quarantine
    const { owned, quarantined } = partitionQueueForPartner([item], 'u2', 'p2');
    expect(owned).toHaveLength(0);
    expect(quarantined).toHaveLength(1);
    expect(quarantined[0].status).toBe('quarantined');
    expect(
      canSafelyRetryOfflineAction(item, 'assigned', { authUserId: 'u2', authPartnerId: 'p2', nowMs: NOW }).allowed,
    ).toBe(false);

    // T23: server state drifted
    expect(canSafelyRetryOfflineAction(item, 'failed', { nowMs: NOW }).allowed).toBe(false);
    // T18–T19: already applied on server
    expect(canSafelyRetryOfflineAction(item, 'accepted', { nowMs: NOW }).allowed).toBe(false);
    // T24: eligible retry when online and state matches
    expect(
      canSafelyRetryOfflineAction(item, 'assigned', {
        authUserId: 'u1',
        authPartnerId: 'p1',
        partnerStatus: 'active',
        nowMs: NOW,
      }).allowed,
    ).toBe(true);

    // Retry cap & cooldown & transient classification
    expect(isEligibleForRetry({ ...item, attempts: 5 }, NOW).eligible).toBe(false);
    expect(
      isEligibleForRetry({ ...item, lastAttemptAt: new Date(NOW - 2000).toISOString() }, NOW)
        .eligible,
    ).toBe(false);
    expect(isTransientRetryableError('Network request failed')).toBe(true);
    expect(isTransientRetryableError('Row level security violation')).toBe(false);
  });

  it('T25: reports storage write failure and serializes concurrent writes', async () => {
    const failWrite: AsyncKeyValueAdapter = {
      async getItem() {
        return null;
      },
      async setItem() {
        throw new Error('quota exceeded');
      },
      async removeItem() {},
    };
    const res = await createOfflineQueueStorage(failWrite).save([]);
    expect(res.ok).toBe(false);
    expect(res.error).toContain('quota exceeded');

    // Verify concurrent serialized saves preserve the last written snapshot cleanly
    const backing = makeMemoryAsyncAdapter();
    const store = createOfflineQueueStorage(backing);
    const a = buildOfflineActionItem({
      id: 'c1',
      kind: 'assignment_status',
      targetId: 't1',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    const b = buildOfflineActionItem({
      id: 'c2',
      kind: 'assignment_status',
      targetId: 't2',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    await Promise.all([store.save([a]), store.save([a, b])]);
    const final = await store.load(NOW);
    expect(final.items).toHaveLength(2);
  });
});

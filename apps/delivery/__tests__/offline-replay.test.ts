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

import {
  buildOfflineActionItem,
  createOfflineQueueReplayCoordinator,
  createOfflineQueueStorage,
  type AsyncKeyValueAdapter,
} from '../src/lib/offlineQueueStorage';

const NOW = Date.parse('2026-12-25T07:00:00.000Z');

function makeMemoryStorage(): AsyncKeyValueAdapter {
  const map = new Map<string, string>();
  return {
    async getItem(k) {
      return map.get(k) ?? null;
    },
    async setItem(k, v) {
      map.set(k, v);
    },
    async removeItem(k) {
      map.delete(k);
    },
  };
}

describe('F12.6C offline queue replay coordinator', () => {
  it('blocks replay before hydration, without auth, or while offline', async () => {
    const coordinator = createOfflineQueueReplayCoordinator();
    const item = buildOfflineActionItem({
      id: 'q1',
      kind: 'assignment_status',
      targetId: 'a1',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    const fetchSpy = vi.fn();
    const execSpy = vi.fn();

    const r1 = await coordinator.run({
      authHydrated: false,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: [item],
      fetchAuthoritativeState: fetchSpy,
      executeAssignmentTransition: execSpy,
    });
    expect(r1.skipped).toBe(true);

    const r2 = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: null,
      partnerId: 'p1',
      isOnline: true,
      storedItems: [item],
      fetchAuthoritativeState: fetchSpy,
      executeAssignmentTransition: execSpy,
    });
    expect(r2.skipped).toBe(true);

    const r3 = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: false,
      storedItems: [item],
      fetchAuthoritativeState: fetchSpy,
      executeAssignmentTransition: execSpy,
    });
    expect(r3.skipped).toBe(true);

    expect(fetchSpy).not.toHaveBeenCalled();
    expect(execSpy).not.toHaveBeenCalled();
  });

  it('replays an eligible persisted action once and drops already-applied duplicates', async () => {
    const backing = makeMemoryStorage();
    const store = createOfflineQueueStorage(backing);
    const item = buildOfflineActionItem({
      id: 'q2',
      kind: 'assignment_status',
      targetId: 'a2',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    await store.save([item]);

    // Simulated restart load
    const loaded = await store.load(NOW + 1000);
    expect(loaded.items).toHaveLength(1);

    const coordinator = createOfflineQueueReplayCoordinator();
    const execSpy = vi.fn(async () => ({ error: null }));

    const okRes = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: loaded.items,
      nowMs: NOW + 1000,
      fetchAuthoritativeState: async () => ({
        error: null,
        partnerId: 'p1',
        partnerStatus: 'active',
        assignments: [{ id: 'a2', status: 'assigned' }],
        shipments: [],
      }),
      executeAssignmentTransition: execSpy,
    });
    expect(okRes.skipped).toBe(false);
    expect(okRes.replayedCount).toBe(1);
    expect(okRes.nextStoredItems).toHaveLength(0);
    expect(execSpy).toHaveBeenCalledTimes(1);

    // Duplicate retry when server already transitioned to 'accepted'
    const dupRes = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: loaded.items,
      nowMs: NOW + 2000,
      fetchAuthoritativeState: async () => ({
        error: null,
        partnerId: 'p1',
        partnerStatus: 'active',
        assignments: [{ id: 'a2', status: 'accepted' }],
        shipments: [],
      }),
      executeAssignmentTransition: execSpy,
    });
    expect(dupRes.droppedAlreadyAppliedCount).toBe(1);
    expect(dupRes.nextStoredItems).toHaveLength(0);
    expect(execSpy).toHaveBeenCalledTimes(1); // NOT executed a second time
  });

  it('rejects expired actions and server-drifted stale actions', async () => {
    const coordinator = createOfflineQueueReplayCoordinator();
    const expired = buildOfflineActionItem({
      id: 'exp-1',
      kind: 'assignment_status',
      targetId: 'a-exp',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      ttlMs: 1000,
      nowMs: NOW,
    });
    const drifted = buildOfflineActionItem({
      id: 'drift-1',
      kind: 'assignment_status',
      targetId: 'a-drift',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    const execSpy = vi.fn();

    const res = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: [expired, drifted],
      nowMs: NOW + 5000,
      fetchAuthoritativeState: async () => ({
        error: null,
        partnerId: 'p1',
        partnerStatus: 'active',
        assignments: [
          { id: 'a-exp', status: 'assigned' },
          { id: 'a-drift', status: 'failed' },
        ],
        shipments: [],
      }),
      executeAssignmentTransition: execSpy,
    });
    expect(res.expiredCount).toBe(1);
    expect(res.reconciliationCount).toBe(1);
    expect(res.nextStoredItems.find((i) => i.id === 'exp-1')?.status).toBe('expired');
    expect(res.nextStoredItems.find((i) => i.id === 'drift-1')?.status).toBe('needs_reconciliation');
    expect(execSpy).not.toHaveBeenCalled();
  });

  it('handles transient vs non-transient failure and blocks concurrent overlapping retries', async () => {
    const coordinator = createOfflineQueueReplayCoordinator();
    const item = buildOfflineActionItem({
      id: 'f1',
      kind: 'assignment_status',
      targetId: 'a-f1',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });

    let releaseFetch!: () => void;
    const fetchGate = new Promise<void>((resolve) => {
      releaseFetch = resolve;
    });

    const p1 = coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: [item],
      nowMs: NOW,
      fetchAuthoritativeState: async () => {
        await fetchGate;
        return {
          error: null,
          partnerId: 'p1',
          partnerStatus: 'active',
          assignments: [{ id: 'a-f1', status: 'assigned' }],
          shipments: [],
        };
      },
      executeAssignmentTransition: async () => ({ error: 'Network request failed' }),
    });

    // Overlapping concurrent call must be blocked immediately
    const p2 = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: [item],
      nowMs: NOW,
      fetchAuthoritativeState: async () => ({
        error: null,
        partnerId: 'p1',
        partnerStatus: 'active',
        assignments: [{ id: 'a-f1', status: 'assigned' }],
        shipments: [],
      }),
      executeAssignmentTransition: async () => ({ error: null }),
    });
    expect(p2.skipped).toBe(true);
    expect(p2.skipReason).toMatch(/already in progress/i);

    releaseFetch();
    const res1 = await p1;
    expect(res1.replayedCount).toBe(0);
    expect(res1.nextStoredItems[0].attempts).toBe(1);
    expect(res1.nextStoredItems[0].status).toBe('queued'); // Transient failure stays retryable

    // Non-transient error moves to needs_reconciliation
    const resPerm = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: res1.nextStoredItems,
      nowMs: NOW + 15_000, // Past 10s cooldown
      fetchAuthoritativeState: async () => ({
        error: null,
        partnerId: 'p1',
        partnerStatus: 'active',
        assignments: [{ id: 'a-f1', status: 'assigned' }],
        shipments: [],
      }),
      executeAssignmentTransition: async () => ({ error: 'Row level security violation' }),
    });
    expect(resPerm.reconciliationCount).toBe(1);
    expect(resPerm.nextStoredItems[0].status).toBe('needs_reconciliation');
  });

  it('flags session expiry cleanly when server returns JWT expired', async () => {
    const coordinator = createOfflineQueueReplayCoordinator();
    const item = buildOfflineActionItem({
      id: 'jwt-1',
      kind: 'assignment_status',
      targetId: 'a-jwt',
      expectedFromStatus: 'assigned',
      nextStatus: 'accepted',
      userId: 'u1',
      partnerId: 'p1',
      nowMs: NOW,
    });
    const res = await coordinator.run({
      authHydrated: true,
      queueHydrated: true,
      userId: 'u1',
      partnerId: 'p1',
      isOnline: true,
      storedItems: [item],
      nowMs: NOW,
      fetchAuthoritativeState: async () => ({
        error: 'JWT expired',
        assignments: [],
        shipments: [],
      }),
      executeAssignmentTransition: async () => ({ error: null }),
    });
    expect(res.skipped).toBe(true);
    expect(res.sessionExpired).toBe(true);
  });
});

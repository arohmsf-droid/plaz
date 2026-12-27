import AsyncStorage from '@react-native-async-storage/async-storage';
import { canSafelyRetryOfflineAction, isAuthSessionExpiredError } from './operations';
import type { OfflineActionItem, OfflineActionStatus, PartnerAccountStatus } from '../types';

export const OFFLINE_QUEUE_STORAGE_KEY = 'plaz.delivery.offline_queue.v1';
export const CURRENT_QUEUE_SCHEMA_VERSION = 1;
export const DEFAULT_QUEUE_TTL_MS = 24 * 60 * 60 * 1000; // 24 hours
export const MAX_QUEUE_RETRY_ATTEMPTS = 5;
export const MIN_RETRY_INTERVAL_MS = 10_000; // 10 seconds

const PERMITTED_ASSIGNMENT_NEXT = new Set(['accepted', 'picked_up', 'in_transit', 'failed']);
const PERMITTED_SHIPMENT_NEXT = new Set([
  'received_at_origin_hub',
  'inspected',
  'consolidated',
  'in_transit',
  'received_at_destination_hub',
  'out_for_delivery',
  'exception',
  'returned',
]);

const FORBIDDEN_SENSITIVE_KEYS = new Set([
  'password',
  'access_token',
  'refresh_token',
  'token',
  'service_role',
  'serviceRoleKey',
  'card',
  'cvv',
  'base64',
  'photo',
  'image',
  'imageData',
]);

const VALID_STATUSES = new Set<OfflineActionStatus>([
  'queued',
  'needs_reconciliation',
  'expired',
  'quarantined',
]);

export interface AsyncKeyValueAdapter {
  getItem(key: string): Promise<string | null>;
  setItem(key: string, value: string): Promise<void>;
  removeItem(key: string): Promise<void>;
}

export interface QueueLoadResult {
  ok: boolean;
  items: OfflineActionItem[];
  migrated: boolean;
  rejectedCount: number;
  error?: string;
}

export interface QueueWriteResult {
  ok: boolean;
  error?: string;
}

interface QueueEnvelope {
  schemaVersion: number;
  items: unknown[];
}

function hasForbiddenKeys(record: Record<string, unknown>): boolean {
  return Object.keys(record).some((k) => FORBIDDEN_SENSITIVE_KEYS.has(k));
}

function isValidIso(value: unknown): value is string {
  if (typeof value !== 'string' || !value.trim()) return false;
  return !Number.isNaN(new Date(value).getTime());
}

function isPermittedTransition(kind: string, nextStatus: string): boolean {
  if (kind === 'assignment_status') return PERMITTED_ASSIGNMENT_NEXT.has(nextStatus);
  if (kind === 'shipment_status') return PERMITTED_SHIPMENT_NEXT.has(nextStatus);
  return false;
}

/**
 * Validates and optionally migrates a single raw queue item to schema v1.
 * Strictly rejects terminal client mutations (`completed`, `delivered`) and
 * any record containing forbidden sensitive keys.
 */
function normalizeQueueRecord(
  raw: unknown,
  envelopeVersion: number,
  nowMs: number,
): { item?: OfflineActionItem; migrated: boolean } {
  if (!raw || typeof raw !== 'object' || Array.isArray(raw)) {
    return { migrated: false };
  }
  const rec = raw as Record<string, unknown>;
  if (hasForbiddenKeys(rec)) {
    return { migrated: false };
  }

  const id = typeof rec.id === 'string' ? rec.id.trim() : '';
  const kind = rec.kind;
  const targetId = typeof rec.targetId === 'string' ? rec.targetId.trim() : '';
  const expectedFromStatus =
    typeof rec.expectedFromStatus === 'string' ? rec.expectedFromStatus.trim() : '';
  const nextStatus = typeof rec.nextStatus === 'string' ? rec.nextStatus.trim() : '';
  const queuedAt = isValidIso(rec.queuedAt) ? rec.queuedAt : '';

  if (
    !id ||
    (kind !== 'assignment_status' && kind !== 'shipment_status') ||
    !targetId ||
    !expectedFromStatus ||
    !nextStatus ||
    !queuedAt ||
    !isPermittedTransition(kind, nextStatus)
  ) {
    return { migrated: false };
  }

  const recordVersion =
    typeof rec.schemaVersion === 'number' ? rec.schemaVersion : envelopeVersion;
  if (recordVersion > CURRENT_QUEUE_SCHEMA_VERSION) {
    return { migrated: false };
  }

  const isLegacy = recordVersion < CURRENT_QUEUE_SCHEMA_VERSION;
  const queuedMs = new Date(queuedAt).getTime();
  const expiresAt = isValidIso(rec.expiresAt)
    ? rec.expiresAt
    : new Date(queuedMs + DEFAULT_QUEUE_TTL_MS).toISOString();
  const idempotencyKey =
    typeof rec.idempotencyKey === 'string' && rec.idempotencyKey.trim()
      ? rec.idempotencyKey.trim()
      : `${kind}:${targetId}:${expectedFromStatus}:${nextStatus}`;
  const attempts =
    typeof rec.attempts === 'number' && Number.isInteger(rec.attempts) && rec.attempts >= 0
      ? rec.attempts
      : 0;
  const rawStatus =
    typeof rec.status === 'string' && VALID_STATUSES.has(rec.status as OfflineActionStatus)
      ? (rec.status as OfflineActionStatus)
      : 'queued';
  const expired = nowMs > new Date(expiresAt).getTime();

  const item: OfflineActionItem = {
    id,
    schemaVersion: CURRENT_QUEUE_SCHEMA_VERSION,
    kind,
    targetId,
    expectedFromStatus,
    nextStatus,
    hubId: typeof rec.hubId === 'string' && rec.hubId.trim() ? rec.hubId.trim() : undefined,
    note: typeof rec.note === 'string' && rec.note.trim() ? rec.note.trim().slice(0, 500) : undefined,
    idempotencyKey,
    userId: typeof rec.userId === 'string' && rec.userId.trim() ? rec.userId.trim() : undefined,
    partnerId:
      typeof rec.partnerId === 'string' && rec.partnerId.trim() ? rec.partnerId.trim() : undefined,
    queuedAt,
    expiresAt,
    attempts,
    lastAttemptAt: isValidIso(rec.lastAttemptAt) ? rec.lastAttemptAt : undefined,
    lastError:
      typeof rec.lastError === 'string' && rec.lastError.trim()
        ? rec.lastError.trim().slice(0, 240)
        : undefined,
    status: expired ? 'expired' : rawStatus,
  };

  return { item, migrated: isLegacy };
}

export function buildOfflineActionItem(input: {
  id: string;
  kind: 'assignment_status' | 'shipment_status';
  targetId: string;
  expectedFromStatus: string;
  nextStatus: string;
  userId: string;
  partnerId: string;
  hubId?: string;
  note?: string;
  ttlMs?: number;
  nowMs?: number;
}): OfflineActionItem {
  if (!isPermittedTransition(input.kind, input.nextStatus)) {
    throw new Error(`Unsupported offline action transition: ${input.kind} -> ${input.nextStatus}`);
  }
  const now = input.nowMs ?? Date.now();
  const ttl = input.ttlMs ?? DEFAULT_QUEUE_TTL_MS;
  return {
    id: input.id,
    schemaVersion: CURRENT_QUEUE_SCHEMA_VERSION,
    kind: input.kind,
    targetId: input.targetId,
    expectedFromStatus: input.expectedFromStatus,
    nextStatus: input.nextStatus,
    hubId: input.hubId?.trim() || undefined,
    note: input.note?.trim().slice(0, 500) || undefined,
    idempotencyKey: `${input.kind}:${input.targetId}:${input.expectedFromStatus}:${input.nextStatus}`,
    userId: input.userId,
    partnerId: input.partnerId,
    queuedAt: new Date(now).toISOString(),
    expiresAt: new Date(now + ttl).toISOString(),
    attempts: 0,
    status: 'queued',
  };
}

export function isOfflineActionExpired(item: OfflineActionItem, nowMs = Date.now()): boolean {
  const exp = new Date(item.expiresAt).getTime();
  if (Number.isNaN(exp)) return true;
  return nowMs > exp;
}

export function isTransientRetryableError(message: string | null | undefined): boolean {
  if (!message) return false;
  return /network request failed|failed to fetch|offline|timed? ?out|econnreset|enotfound|502|503|504/i.test(
    message,
  );
}

export function isEligibleForRetry(
  item: OfflineActionItem,
  nowMs = Date.now(),
): { eligible: boolean; reason?: string } {
  if (item.status !== 'queued') {
    return { eligible: false, reason: `Action status is ${item.status}.` };
  }
  if (isOfflineActionExpired(item, nowMs)) {
    return { eligible: false, reason: 'Queued action has expired.' };
  }
  if (item.attempts >= MAX_QUEUE_RETRY_ATTEMPTS) {
    return { eligible: false, reason: 'Maximum retry attempts reached.' };
  }
  if (item.lastAttemptAt) {
    const lastMs = new Date(item.lastAttemptAt).getTime();
    if (!Number.isNaN(lastMs) && nowMs - lastMs < MIN_RETRY_INTERVAL_MS) {
      return { eligible: false, reason: 'Retry cooldown active.' };
    }
  }
  return { eligible: true };
}

/**
 * Ensures one partner can never view or replay another partner's queued records.
 */
export function partitionQueueForPartner(
  items: OfflineActionItem[],
  authUserId: string,
  authPartnerId: string,
): { owned: OfflineActionItem[]; quarantined: OfflineActionItem[] } {
  const owned: OfflineActionItem[] = [];
  const quarantined: OfflineActionItem[] = [];
  for (const item of items) {
    const userMatches = item.userId === authUserId;
    const partnerMatches = item.partnerId === authPartnerId;
    if (userMatches && partnerMatches) {
      owned.push(item);
    } else {
      quarantined.push({ ...item, status: 'quarantined' });
    }
  }
  return { owned, quarantined };
}

/**
 * Serialized AsyncStorage persistence manager for the delivery offline queue.
 * - Serializes writes so concurrent updates cannot overwrite newer state.
 * - Fails closed on corrupted JSON or unsupported future schema versions.
 * - Deduplicates by idempotencyKey.
 */
export function createOfflineQueueStorage(adapter: AsyncKeyValueAdapter) {
  let writeChain: Promise<unknown> = Promise.resolve();

  function enqueueSerialized<T>(fn: () => Promise<T>): Promise<T> {
    const next = writeChain.then(fn, fn);
    writeChain = next.then(
      () => undefined,
      () => undefined,
    );
    return next;
  }

  return {
    async load(nowMs = Date.now()): Promise<QueueLoadResult> {
      let raw: string | null;
      try {
        raw = await adapter.getItem(OFFLINE_QUEUE_STORAGE_KEY);
      } catch (err) {
        return {
          ok: false,
          items: [],
          migrated: false,
          rejectedCount: 0,
          error: (err as Error).message || 'Failed to read offline queue storage.',
        };
      }

      if (!raw) {
        return { ok: true, items: [], migrated: false, rejectedCount: 0 };
      }

      let parsed: unknown;
      try {
        parsed = JSON.parse(raw);
      } catch {
        return {
          ok: false,
          items: [],
          migrated: false,
          rejectedCount: 0,
          error: 'Offline queue storage is corrupted (invalid JSON). Failing closed.',
        };
      }

      let envelopeVersion = 0;
      let rawItems: unknown[];
      if (Array.isArray(parsed)) {
        // Legacy v0 bare array format
        envelopeVersion = 0;
        rawItems = parsed;
      } else if (parsed && typeof parsed === 'object') {
        const obj = parsed as Partial<QueueEnvelope>;
        if (typeof obj.schemaVersion !== 'number' || !Array.isArray(obj.items)) {
          return {
            ok: false,
            items: [],
            migrated: false,
            rejectedCount: 0,
            error: 'Offline queue envelope has invalid structure. Failing closed.',
          };
        }
        if (obj.schemaVersion > CURRENT_QUEUE_SCHEMA_VERSION) {
          return {
            ok: false,
            items: [],
            migrated: false,
            rejectedCount: 0,
            error: `Unsupported offline queue schema version (${obj.schemaVersion}). Failing closed.`,
          };
        }
        envelopeVersion = obj.schemaVersion;
        rawItems = obj.items;
      } else {
        return {
          ok: false,
          items: [],
          migrated: false,
          rejectedCount: 0,
          error: 'Offline queue storage has unexpected format. Failing closed.',
        };
      }

      const seenIdempotency = new Set<string>();
      const valid: OfflineActionItem[] = [];
      let migrated = envelopeVersion < CURRENT_QUEUE_SCHEMA_VERSION;
      let rejectedCount = 0;

      for (const entry of rawItems) {
        const res = normalizeQueueRecord(entry, envelopeVersion, nowMs);
        if (!res.item) {
          rejectedCount += 1;
          continue;
        }
        if (res.migrated) migrated = true;
        if (seenIdempotency.has(res.item.idempotencyKey)) {
          rejectedCount += 1;
          continue;
        }
        seenIdempotency.add(res.item.idempotencyKey);
        valid.push(res.item);
      }

      return { ok: true, items: valid, migrated, rejectedCount };
    },

    save(items: OfflineActionItem[]): Promise<QueueWriteResult> {
      return enqueueSerialized(async () => {
        try {
          const envelope: QueueEnvelope = {
            schemaVersion: CURRENT_QUEUE_SCHEMA_VERSION,
            items,
          };
          await adapter.setItem(OFFLINE_QUEUE_STORAGE_KEY, JSON.stringify(envelope));
          return { ok: true };
        } catch (err) {
          return {
            ok: false,
            error: (err as Error).message || 'Failed to persist offline queue.',
          };
        }
      });
    },

    clear(): Promise<QueueWriteResult> {
      return enqueueSerialized(async () => {
        try {
          await adapter.removeItem(OFFLINE_QUEUE_STORAGE_KEY);
          return { ok: true };
        } catch (err) {
          return {
            ok: false,
            error: (err as Error).message || 'Failed to clear offline queue.',
          };
        }
      });
    },
  };
}

export const offlineQueueStorage = createOfflineQueueStorage({
  getItem: (key) => AsyncStorage.getItem(key),
  setItem: (key, value) => AsyncStorage.setItem(key, value),
  removeItem: (key) => AsyncStorage.removeItem(key),
});

export interface ReplayExecutionInput {
  authHydrated: boolean;
  queueHydrated: boolean;
  userId: string | null;
  partnerId: string | null;
  isOnline: boolean;
  storedItems: OfflineActionItem[];
  nowMs?: number;
  fetchAuthoritativeState: () => Promise<{
    error: string | null;
    partnerId?: string | null;
    partnerStatus?: PartnerAccountStatus | string | null;
    assignments: Array<{ id: string; status: string }>;
    shipments: Array<{ id: string; status: string }>;
  }>;
  executeAssignmentTransition: (
    item: OfflineActionItem,
  ) => Promise<{ error: string | null }>;
}

export interface ReplayExecutionResult {
  skipped: boolean;
  skipReason?: string;
  replayedCount: number;
  droppedAlreadyAppliedCount: number;
  expiredCount: number;
  reconciliationCount: number;
  sessionExpired: boolean;
  nextStoredItems: OfflineActionItem[];
  messages: string[];
}

/**
 * Single-flight offline queue replay coordinator (F12.6C).
 * Prevents concurrent overlapping retries, requires hydration + auth + online
 * state, re-fetches authoritative server state BEFORE every replay, preserves
 * canSafelyRetryOfflineAction(), and never silently replays stale items.
 */
export function createOfflineQueueReplayCoordinator() {
  let inFlight = false;

  return {
    isRunning(): boolean {
      return inFlight;
    },

    async run(input: ReplayExecutionInput): Promise<ReplayExecutionResult> {
      const baseSkip = (reason: string): ReplayExecutionResult => ({
        skipped: true,
        skipReason: reason,
        replayedCount: 0,
        droppedAlreadyAppliedCount: 0,
        expiredCount: 0,
        reconciliationCount: 0,
        sessionExpired: false,
        nextStoredItems: input.storedItems,
        messages: [reason],
      });

      if (inFlight) {
        return baseSkip('Offline retry already in progress (concurrent replay blocked).');
      }
      if (!input.authHydrated || !input.queueHydrated) {
        return baseSkip('Waiting for session and offline queue hydration before retry.');
      }
      if (!input.userId || !input.partnerId) {
        return baseSkip('Authenticated partner session required before replay.');
      }
      if (!input.isOnline) {
        return baseSkip('Still offline — cannot verify server state before retrying.');
      }

      inFlight = true;
      try {
        const nowMs = input.nowMs ?? Date.now();
        const fresh = await input.fetchAuthoritativeState();
        if (fresh.error) {
          const expired = isAuthSessionExpiredError(fresh.error);
          return {
            ...baseSkip(fresh.error),
            sessionExpired: expired,
          };
        }
        if (fresh.partnerId !== input.partnerId) {
          return baseSkip('Partner identity mismatch — offline replay blocked.');
        }
        if (fresh.partnerStatus !== 'active') {
          return baseSkip('Partner account is not active — offline replay blocked.');
        }

        const { owned } = partitionQueueForPartner(
          input.storedItems,
          input.userId,
          input.partnerId,
        );
        // Preserve other partners' queued items unmutated when writing back to shared-device storage.
        const otherPartnerItems = input.storedItems.filter(
          (item) => item.userId !== input.userId || item.partnerId !== input.partnerId,
        );

        const nextOwned: OfflineActionItem[] = [];
        const messages: string[] = [];
        let replayedCount = 0;
        let droppedAlreadyAppliedCount = 0;
        let expiredCount = 0;
        let reconciliationCount = 0;
        let sessionExpired = false;

        for (const item of owned) {
          if (isOfflineActionExpired(item, nowMs)) {
            expiredCount += 1;
            messages.push(`Expired queued action ${item.id} — blocked from replay.`);
            nextOwned.push({
              ...item,
              status: 'expired',
              lastError: 'Queued action expired before replay.',
            });
            continue;
          }

          const eligibility = isEligibleForRetry(item, nowMs);
          if (!eligibility.eligible) {
            nextOwned.push(
              item.status === 'queued'
                ? { ...item, lastError: eligibility.reason }
                : item,
            );
            if (eligibility.reason) messages.push(eligibility.reason);
            continue;
          }

          const currentStatus =
            item.kind === 'assignment_status'
              ? fresh.assignments.find((a) => a.id === item.targetId)?.status
              : fresh.shipments.find((s) => s.id === item.targetId)?.status;

          const check = canSafelyRetryOfflineAction(item, currentStatus, {
            authUserId: input.userId,
            authPartnerId: input.partnerId,
            partnerStatus: fresh.partnerStatus,
            nowMs,
          });

          if (!check.allowed) {
            if (currentStatus === item.nextStatus) {
              droppedAlreadyAppliedCount += 1;
              messages.push(check.reason ?? 'Already applied on server — discarded.');
              continue;
            }
            reconciliationCount += 1;
            messages.push(check.reason ?? 'Stale queued action requires reconciliation.');
            nextOwned.push({
              ...item,
              status: 'needs_reconciliation',
              lastError: check.reason,
            });
            continue;
          }

          if (item.kind !== 'assignment_status') {
            reconciliationCount += 1;
            nextOwned.push({
              ...item,
              status: 'needs_reconciliation',
              lastError: 'Shipment transitions require live confirmation in Hubs/Pickups.',
            });
            continue;
          }

          const res = await input.executeAssignmentTransition(item);
          if (res.error) {
            if (isAuthSessionExpiredError(res.error)) {
              sessionExpired = true;
              messages.push('Session expired during retry.');
              nextOwned.push({ ...item, lastError: 'Session expired before retry.' });
              continue;
            }
            const transient = isTransientRetryableError(res.error);
            if (!transient) reconciliationCount += 1;
            nextOwned.push({
              ...item,
              attempts: item.attempts + 1,
              lastAttemptAt: new Date(nowMs).toISOString(),
              lastError: res.error,
              status: transient ? 'queued' : 'needs_reconciliation',
            });
            messages.push(res.error);
          } else {
            replayedCount += 1;
          }
        }

        return {
          skipped: false,
          replayedCount,
          droppedAlreadyAppliedCount,
          expiredCount,
          reconciliationCount,
          sessionExpired,
          nextStoredItems: [...otherPartnerItems, ...nextOwned],
          messages,
        };
      } finally {
        inFlight = false;
      }
    },
  };
}

import { describe, expect, it, vi } from 'vitest';
import {
  canTogglePartnerAvailability,
  createAvailabilityToggleController,
} from '../src/lib/operations';

describe('F12.6D partner availability switch hardening', () => {
  it('1-3: disables switch for pending, rejected, and suspended partners; enables for active', () => {
    const pending = canTogglePartnerAvailability({
      partnerStatus: 'pending',
      isOnline: true,
      isUpdating: false,
      currentValue: false,
    });
    expect(pending.allowed).toBe(false);
    expect(pending.label).toBe('Locked');
    expect(pending.reason).toMatch(/pending/i);

    const suspended = canTogglePartnerAvailability({
      partnerStatus: 'suspended',
      isOnline: true,
      isUpdating: false,
      currentValue: false,
    });
    expect(suspended.allowed).toBe(false);
    expect(suspended.label).toBe('Locked');
    expect(suspended.reason).toMatch(/suspended/i);

    const rejected = canTogglePartnerAvailability({
      partnerStatus: 'rejected',
      isOnline: true,
      isUpdating: false,
      currentValue: false,
    });
    expect(rejected.allowed).toBe(false);

    const active = canTogglePartnerAvailability({
      partnerStatus: 'active',
      isOnline: true,
      isUpdating: false,
      currentValue: false,
    });
    expect(active.allowed).toBe(true);
    expect(active.label).toBe('Offline');
  });

  it('4-5: transitions offline -> online and online -> offline via server confirmation', async () => {
    const ctrl = createAvailabilityToggleController();
    const goOnline = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: false,
      nextValue: true,
      updateRpc: async (next) => ({ data: { is_available: next }, error: null }),
    });
    expect(goOnline.updated).toBe(true);
    expect(goOnline.isAvailable).toBe(true);

    const goOffline = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: true,
      nextValue: false,
      updateRpc: async (next) => ({ data: { is_available: next }, error: null }),
    });
    expect(goOffline.updated).toBe(true);
    expect(goOffline.isAvailable).toBe(false);
  });

  it('6: restores exact last confirmed server state on network/RPC failure', async () => {
    const ctrl = createAvailabilityToggleController();
    const res = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: false,
      nextValue: true,
      updateRpc: async () => ({ data: null, error: 'Network request failed' }),
    });
    expect(res.updated).toBe(false);
    expect(res.isAvailable).toBe(false); // Restored last confirmed server state
    expect(res.error).toMatch(/Network request failed/i);

    const expRes = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: true,
      nextValue: false,
      updateRpc: async () => ({ data: null, error: 'JWT expired' }),
    });
    expect(expRes.updated).toBe(false);
    expect(expRes.isAvailable).toBe(true);
    expect(expRes.sessionExpired).toBe(true);
  });

  it('7: blocks concurrent overlapping switch attempts', async () => {
    const ctrl = createAvailabilityToggleController();
    let release!: () => void;
    const gate = new Promise<void>((r) => {
      release = r;
    });
    const rpcSpy = vi.fn(async (next: boolean) => {
      await gate;
      return { data: { is_available: next }, error: null };
    });

    const p1 = ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: false,
      nextValue: true,
      updateRpc: rpcSpy,
    });
    expect(ctrl.isUpdating()).toBe(true);

    const p2 = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: true,
      lastConfirmed: false,
      nextValue: false,
      updateRpc: rpcSpy,
    });
    expect(p2.updated).toBe(false);
    expect(p2.error).toMatch(/in progress/i);

    release();
    const r1 = await p1;
    expect(r1.updated).toBe(true);
    expect(r1.isAvailable).toBe(true);
    expect(rpcSpy).toHaveBeenCalledTimes(1);
    expect(ctrl.isUpdating()).toBe(false);
  });

  it('8: never allows toggling while device is offline (server state stays authoritative)', async () => {
    const ctrl = createAvailabilityToggleController();
    const rpcSpy = vi.fn();
    const res = await ctrl.toggle({
      partnerStatus: 'active',
      isOnline: false,
      lastConfirmed: true,
      nextValue: false,
      updateRpc: rpcSpy,
    });
    expect(res.updated).toBe(false);
    expect(res.isAvailable).toBe(true);
    expect(rpcSpy).not.toHaveBeenCalled();
  });
});

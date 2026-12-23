import { describe, expect, it, vi } from 'vitest';
import {
  adminUpsertHubPostalCode,
  isValidIndianPinCode,
} from '../src/hub-serviceability';

describe('hub-serviceability helpers', () => {
  it('validates 6-digit Indian PIN codes strictly', () => {
    expect(isValidIndianPinCode('560038')).toBe(true);
    expect(isValidIndianPinCode(' 560008 ')).toBe(true);
    expect(isValidIndianPinCode('56003')).toBe(false);
    expect(isValidIndianPinCode('5600381')).toBe(false);
    expect(isValidIndianPinCode('56003A')).toBe(false);
    expect(isValidIndianPinCode('')).toBe(false);
  });

  it('rejects invalid PIN client-side without invoking RPC', async () => {
    const rpc = vi.fn();
    const res = await adminUpsertHubPostalCode({ rpc } as never, {
      hubId: 'hub-1',
      postalCode: '56003',
      isActive: true,
    });
    expect(res.error).toContain('6 numeric digits');
    expect(rpc).not.toHaveBeenCalled();
  });

  it('invokes admin_upsert_hub_postal_code with trimmed PIN and reason', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, postal_code: '560038', is_active: true, action: 'HUB_PIN_ADDED' },
      error: null,
    });
    const res = await adminUpsertHubPostalCode({ rpc } as never, {
      hubId: 'hub-1',
      postalCode: ' 560038 ',
      isActive: true,
      reason: 'Initial coverage',
    });
    expect(res.error).toBeNull();
    expect(rpc).toHaveBeenCalledWith('admin_upsert_hub_postal_code', {
      p_hub_id: 'hub-1',
      p_postal_code: '560038',
      p_is_active: true,
      p_reason: 'Initial coverage',
    });
  });
});

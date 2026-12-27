import { beforeEach, describe, expect, it, vi } from 'vitest';

const mockUpload = vi.fn();
const mockRemove = vi.fn();
const mockInsert = vi.fn();
const mockSelect = vi.fn();
const mockEq = vi.fn();
const mockMaybeSingle = vi.fn();
const mockInvoke = vi.fn();

vi.mock('../src/lib/supabase', () => ({
  deliverySupabase: {
    storage: {
      from: () => ({
        upload: (...args: unknown[]) => mockUpload(...args),
        remove: (...args: unknown[]) => mockRemove(...args),
      }),
    },
    from: () => ({
      insert: (...args: unknown[]) => mockInsert(...args),
      select: (...args: unknown[]) => mockSelect(...args),
    }),
    functions: {
      invoke: (...args: unknown[]) => mockInvoke(...args),
    },
  },
}));

import { resolveEvidenceScanStatus, uploadDeliveryEvidence } from '../src/lib/media';

const ORDER_ID = '11111111-1111-4111-8111-111111111111';
const EVIDENCE_ID = '22222222-2222-4222-8222-222222222222';
const USER_ID = '33333333-3333-4333-8333-333333333333';

const BASE_PARAMS = {
  orderId: ORDER_ID,
  uploadedBy: USER_ID,
  stage: 'delivery_pod' as const,
  evidenceId: EVIDENCE_ID,
  uri: 'file:///tmp/pod.jpg',
  mimeType: 'image/jpeg',
  sizeBytes: 12_345,
};

describe('F12.37 delivery evidence upload lifecycle (F36-P1-01)', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    globalThis.fetch = vi.fn(async () => ({
      blob: async () => new Blob(['fake-jpg'], { type: 'image/jpeg' }),
    })) as unknown as typeof fetch;

    mockUpload.mockResolvedValue({ error: null });
    mockRemove.mockResolvedValue({ error: null });
    mockInsert.mockResolvedValue({ error: null });
    mockSelect.mockReturnValue({ eq: (...args: unknown[]) => mockEq(...args) });
    mockEq.mockReturnValue({ maybeSingle: (...args: unknown[]) => mockMaybeSingle(...args) });
  });

  it('normalizes Edge Function scanStatus strictly fail-closed', () => {
    expect(resolveEvidenceScanStatus({ scanStatus: 'clean' }, null)).toBe('clean');
    expect(resolveEvidenceScanStatus({ scanStatus: 'quarantined' }, { message: '422' })).toBe('quarantined');
    expect(resolveEvidenceScanStatus({ scanStatus: 'quarantined' }, null)).toBe('quarantined');
    expect(resolveEvidenceScanStatus({ scanStatus: 'scan_failed' }, null)).toBe('scan_failed');
    expect(resolveEvidenceScanStatus({ scanStatus: 'clean' }, { message: 'invoke error' })).toBe('scan_failed');
    expect(resolveEvidenceScanStatus({ scanStatus: 'infected' }, null)).toBe('scan_failed');
    expect(resolveEvidenceScanStatus({}, null)).toBe('scan_failed');
  });

  it('inserts order_evidence row BEFORE invoking media-validate-upload and reads checksum', async () => {
    const order: string[] = [];
    mockUpload.mockImplementationOnce(async () => {
      order.push('upload');
      return { error: null };
    });
    mockInsert.mockImplementationOnce(async (row: Record<string, unknown>) => {
      order.push('insert');
      expect(row.scan_status).toBe('pending');
      expect(row.sha256_checksum).toBeNull();
      return { error: null };
    });
    mockInvoke.mockImplementationOnce(async () => {
      order.push('validate');
      return {
        data: { scanStatus: 'clean', checksum: 'abc123def456' },
        error: null,
      };
    });

    const res = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(order).toEqual(['upload', 'insert', 'validate']);
    expect(res.ok).toBe(true);
    expect(res.scanStatus).toBe('clean');
    expect(res.sha256Checksum).toBe('abc123def456');
  });

  it('returns ok=false and quarantined when backend rejects or flags malware', async () => {
    mockInvoke.mockResolvedValueOnce({
      data: { scanStatus: 'quarantined', reason: 'EICAR-Test-Signature' },
      error: { message: 'Edge Function returned 422' },
    });

    const res = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(res.ok).toBe(false);
    expect(res.scanStatus).toBe('quarantined');
    expect(res.message).toMatch(/quarantined/i);
    expect(res.message).toMatch(/EICAR/i);
  });

  it('returns ok=false and scan_failed on scanner outage or invocation error', async () => {
    mockInvoke.mockResolvedValueOnce({
      data: { scanStatus: 'scan_failed', error: 'scanner_unconfigured_fail_closed' },
      error: null,
    });
    const res1 = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(res1.ok).toBe(false);
    expect(res1.scanStatus).toBe('scan_failed');

    mockInvoke.mockResolvedValueOnce({
      data: null,
      error: { message: 'FunctionsHttpError: 500' },
    });
    const res2 = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(res2.ok).toBe(false);
    expect(res2.scanStatus).toBe('scan_failed');
  });

  it('handles idempotent retry on matching 23505 row without creating duplicate and blocks mismatched owner', async () => {
    mockUpload.mockResolvedValueOnce({ error: { message: 'The resource already exists' } });
    mockInsert.mockResolvedValueOnce({ error: { code: '23505', message: 'duplicate key value' } });
    mockMaybeSingle.mockResolvedValueOnce({
      data: {
        id: EVIDENCE_ID,
        order_id: ORDER_ID,
        storage_path: `${ORDER_ID}/delivery_pod/${EVIDENCE_ID}.jpg`,
        uploaded_by: USER_ID,
      },
      error: null,
    });
    mockInvoke.mockResolvedValueOnce({
      data: { scanStatus: 'clean', checksum: 'retrysha' },
      error: null,
    });

    const retryRes = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(retryRes.ok).toBe(true);
    expect(retryRes.scanStatus).toBe('clean');

    mockUpload.mockResolvedValueOnce({ error: { message: 'The resource already exists' } });
    mockInsert.mockResolvedValueOnce({ error: { code: '23505', message: 'duplicate key value' } });
    mockMaybeSingle.mockResolvedValueOnce({
      data: {
        id: EVIDENCE_ID,
        order_id: ORDER_ID,
        storage_path: `${ORDER_ID}/delivery_pod/${EVIDENCE_ID}.jpg`,
        uploaded_by: '99999999-9999-4999-8999-999999999999',
      },
      error: null,
    });

    const conflictRes = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(conflictRes.ok).toBe(false);
    expect(conflictRes.message).toMatch(/conflict/i);
    expect(mockInvoke).toHaveBeenCalledTimes(1);
  });

  it('removes orphaned object and skips validation when non-duplicate metadata insert fails', async () => {
    mockInsert.mockResolvedValueOnce({ error: { code: '42501', message: 'RLS violation' } });

    const res = await uploadDeliveryEvidence(BASE_PARAMS);
    expect(res.ok).toBe(false);
    expect(mockRemove).toHaveBeenCalledWith([`${ORDER_ID}/delivery_pod/${EVIDENCE_ID}.jpg`]);
    expect(mockInvoke).not.toHaveBeenCalled();
  });
});

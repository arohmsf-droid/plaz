import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import { uploadMediaWithRetry } from '../src/storage';

function makeClient(opts: {
  uploadResults?: Array<{ error: { message: string } | null }>;
  invokeResult: { data: unknown; error: { message: string } | null };
}) {
  const upload = vi.fn();
  const remove = vi.fn().mockResolvedValue({ error: null });
  const results = opts.uploadResults ?? [{ error: null }];
  for (const r of results) upload.mockResolvedValueOnce(r);

  const invoke = vi.fn().mockResolvedValue(opts.invokeResult);
  const client = {
    storage: { from: () => ({ upload, remove }) },
    functions: { invoke },
  } as unknown as SupabaseClient;
  return { client, upload, remove, invoke };
}

const FILE = new Blob(['%PDF-1.4\nhello'], { type: 'application/pdf' });

describe('F12.37 uploadMediaWithRetry validation error propagation (F36-P1-02)', () => {
  it('returns ok=true only when media-validate-upload confirms clean', async () => {
    const { client } = makeClient({
      invokeResult: { data: { scanStatus: 'clean', checksum: 'abc' }, error: null },
    });

    const res = await uploadMediaWithRetry({
      supabase: client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });

    expect(res.ok).toBe(true);
    expect(res.scanStatus).toBe('clean');
    expect(res.error).toBeUndefined();
  });

  it('returns ok=false when validation quarantines file (even on HTTP 422 error)', async () => {
    const { client } = makeClient({
      invokeResult: {
        data: { scanStatus: 'quarantined', reason: 'Magic bytes mismatch' },
        error: { message: 'Edge Function returned 422' },
      },
    });

    const res = await uploadMediaWithRetry({
      supabase: client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });

    expect(res.ok).toBe(false);
    expect(res.scanStatus).toBe('quarantined');
    expect(res.error).toContain('Magic bytes mismatch');
  });

  it('returns ok=false and scan_failed on scanner outage, error, or unexpected status', async () => {
    const c1 = makeClient({
      invokeResult: {
        data: { scanStatus: 'scan_failed', reason: 'scanner_unconfigured_fail_closed' },
        error: null,
      },
    });
    const r1 = await uploadMediaWithRetry({
      supabase: c1.client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });
    expect(r1.ok).toBe(false);
    expect(r1.scanStatus).toBe('scan_failed');

    const c2 = makeClient({
      invokeResult: { data: null, error: { message: 'Scanner unreachable' } },
    });
    const r2 = await uploadMediaWithRetry({
      supabase: c2.client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });
    expect(r2.ok).toBe(false);
    expect(r2.scanStatus).toBe('scan_failed');
    expect(r2.error).toContain('Scanner unreachable');

    const c3 = makeClient({
      invokeResult: { data: { scanStatus: 'unknown_state' }, error: null },
    });
    const r3 = await uploadMediaWithRetry({
      supabase: c3.client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });
    expect(r3.ok).toBe(false);
    expect(r3.scanStatus).toBe('scan_failed');
  });

  it('returns ok=false when scan status remains pending', async () => {
    const { client } = makeClient({
      invokeResult: { data: { scanStatus: 'pending' }, error: null },
    });
    const res = await uploadMediaWithRetry({
      supabase: client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });
    expect(res.ok).toBe(false);
    expect(res.scanStatus).toBe('pending');
  });

  it('retries transient upload failure and cleans up orphan on metadata error', async () => {
    const c1 = makeClient({
      uploadResults: [{ error: { message: 'timeout' } }, { error: null }],
      invokeResult: { data: { scanStatus: 'clean' }, error: null },
    });
    const ok = await uploadMediaWithRetry({
      supabase: c1.client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
    });
    expect(ok.ok).toBe(true);
    expect(c1.upload).toHaveBeenCalledTimes(2);

    const c2 = makeClient({
      invokeResult: { data: { scanStatus: 'clean' }, error: null },
    });
    const metaFail = await uploadMediaWithRetry({
      supabase: c2.client,
      bucket: 'verification-documents',
      path: 'p1/originals/partner_docs/d1.pdf',
      file: FILE,
      contentType: 'application/pdf',
      commitMetadata: async () => ({ error: { message: 'DB error' } }),
    });
    expect(metaFail.ok).toBe(false);
    expect(c2.remove).toHaveBeenCalledWith(['p1/originals/partner_docs/d1.pdf']);
    expect(c2.invoke).not.toHaveBeenCalled();
  });
});

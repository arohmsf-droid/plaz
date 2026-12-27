import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { createMalwareScanner } from '../_shared/malware-scanner';
import { getMissingPartnerDocs } from '../../../packages/api/src/partner-kyc';

const SAMPLE_PDF = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37]);

function mockDenoEnv(values: Record<string, string | undefined>) {
  (globalThis as unknown as { Deno: { env: { get: (k: string) => string | undefined } } }).Deno = {
    env: { get: (k: string) => values[k] },
  };
}

describe('F12.32 hosted ClamAV readiness & approval-gate contracts', () => {
  const origFetch = globalThis.fetch;
  const origDeno = (globalThis as unknown as { Deno?: unknown }).Deno;

  beforeEach(() => {
    mockDenoEnv({
      MALWARE_SCANNER_API_URL: 'https://scanner.internal.example',
      MALWARE_SCANNER_API_KEY: 'test-scanner-key',
    });
  });

  afterEach(() => {
    globalThis.fetch = origFetch;
    if (origDeno === undefined) {
      delete (globalThis as unknown as { Deno?: unknown }).Deno;
    } else {
      (globalThis as unknown as { Deno?: unknown }).Deno = origDeno;
    }
    vi.restoreAllMocks();
  });

  it.each([401, 403])('fails closed (scan_failed) on HTTP %i auth rejection without leaking API key', async (status) => {
    globalThis.fetch = vi.fn().mockResolvedValue(new Response('Unauthorized', { status }));
    const res = await createMalwareScanner()!.scan(SAMPLE_PDF, 'application/pdf');
    expect(res.status).toBe('scan_failed');
    expect(res.error).toBe(`Scanner HTTP ${status}`);
    expect(JSON.stringify(res)).not.toContain('test-scanner-key');
  });

  it('fails closed when response JSON is missing required status field', async () => {
    globalThis.fetch = vi
      .fn()
      .mockResolvedValueOnce(new Response(JSON.stringify({}), { status: 200 }))
      .mockResolvedValueOnce(new Response(JSON.stringify({ engine: 'clamav' }), { status: 200 }));

    const scanner = createMalwareScanner()!;
    expect((await scanner.scan(SAMPLE_PDF, 'application/pdf')).status).toBe('scan_failed');
    expect((await scanner.scan(SAMPLE_PDF, 'application/pdf')).status).toBe('scan_failed');
  });

  it('keeps scan_failed and quarantined documents ineligible for Partner KYC approval', () => {
    const missing = getMissingPartnerDocs('individual', [
      { document_type: 'identity_proof', status: 'approved', scan_status: 'scan_failed' },
      { document_type: 'driving_licence', status: 'approved', scan_status: 'quarantined' },
      { document_type: 'vehicle_rc', status: 'approved', scan_status: 'pending' },
      { document_type: 'address_proof', status: 'approved', scan_status: 'clean' },
    ]);
    expect(missing).toEqual(['identity_proof', 'driving_licence', 'vehicle_rc']);
  });
});

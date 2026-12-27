import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import { persistMediaScanResult } from '../media-validate-upload/persist';

const MIG_00052 = readFileSync(
  resolve(__dirname, '../../migrations/00052_service_role_table_grants.sql'),
  'utf8',
);
const RB_00052 = readFileSync(
  resolve(__dirname, '../../migrations/rollback/00052_rollback.sql'),
  'utf8',
);

function makeMockClient(errorsByTable: Record<string, { code?: string; message: string } | null> = {}) {
  const calls: Array<{ table: string; patch: Record<string, unknown>; col: string; val: string }> = [];
  const client = {
    from: vi.fn((table: string) => ({
      update: vi.fn((patch: Record<string, unknown>) => ({
        eq: vi.fn(async (col: string, val: string) => {
          calls.push({ table, patch, col, val });
          return { error: errorsByTable[table] ?? null };
        }),
      })),
    })),
  };
  return { client, calls };
}

describe('F12.40B media-validate-upload persistence error handling & 00052 contract', () => {
  it('persists clean scan result on partner_documents successfully', async () => {
    const { client, calls } = makeMockClient();
    const res = await persistMediaScanResult(
      client,
      'verification-documents',
      '11111111-1111-4111-8111-111111111111/originals/partner_docs/22222222-2222-4222-8222-222222222222.pdf',
      { scan_status: 'clean', sha256_checksum: 'abc123' },
    );
    expect(res).toEqual({ ok: true });
    expect(calls).toHaveLength(1);
    expect(calls[0].table).toBe('partner_documents');
    expect(calls[0].col).toBe('storage_path');
  });

  it('fails closed when partner_documents update returns 42501 permission denied', async () => {
    const { client } = makeMockClient({
      partner_documents: { code: '42501', message: 'permission denied for table partner_documents' },
    });
    const res = await persistMediaScanResult(
      client,
      'verification-documents',
      '11111111-1111-4111-8111-111111111111/originals/partner_docs/22222222-2222-4222-8222-222222222222.pdf',
      { scan_status: 'clean', sha256_checksum: 'abc123' },
    );
    expect(res.ok).toBe(false);
    expect(res.failedTable).toBe('partner_documents');
    expect(res.errorCode).toBe('42501');
  });

  it('persists quarantined and scan_failed outcomes and reports DB failures on seller_docs + lab_reports', async () => {
    const { client, calls } = makeMockClient({
      lab_reports: { code: '42501', message: 'permission denied for table lab_reports' },
    });
    const res = await persistMediaScanResult(
      client,
      'verification-documents',
      '11111111-1111-4111-8111-111111111111/originals/seller_docs/22222222-2222-4222-8222-222222222222.pdf',
      { scan_status: 'quarantined', sha256_checksum: 'deadbeef' },
    );
    expect(calls.map((c) => c.table)).toEqual(['seller_documents', 'lab_reports']);
    expect(res.ok).toBe(false);
    expect(res.failedTable).toBe('lab_reports');

    const okScanFail = makeMockClient();
    const res2 = await persistMediaScanResult(
      okScanFail.client,
      'order-evidence',
      '11111111-1111-4111-8111-111111111111/delivery_pod/22222222-2222-4222-8222-222222222222.jpg',
      { scan_status: 'scan_failed', sha256_checksum: '0000' },
    );
    expect(res2.ok).toBe(true);
    expect(okScanFail.calls[0].table).toBe('order_evidence');
  });

  it('keeps 00052 and rollback strictly least-privilege on partner_documents only', () => {
    expect(MIG_00052).toContain('GRANT SELECT, UPDATE ON TABLE public.partner_documents TO service_role;');
    expect(MIG_00052).not.toMatch(/GRANT ALL/i);
    expect(MIG_00052).not.toMatch(/TO (PUBLIC|anon|authenticated)/i);
    expect(RB_00052).toContain('REVOKE SELECT, UPDATE ON TABLE public.partner_documents FROM service_role;');
  });
});

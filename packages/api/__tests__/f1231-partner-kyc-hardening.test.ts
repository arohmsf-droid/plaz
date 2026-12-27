import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import { reviewPartnerDocument } from '../src/partner-kyc';
import { resolveSafeDeepLink } from '../src/notifications';

const MIG_00049 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/00049_partner_kyc_storage_rls_and_notification_hardening.sql'),
  'utf8',
);
const RB_00049 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/rollback/00049_rollback.sql'),
  'utf8',
);

describe('F12.31 Partner KYC hardening, More Info, and migration 00049 contracts', () => {
  it('validates min 5-char note for more_info and calls review_partner_document RPC', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: { ok: true, document_id: 'doc-1', status: 'under_review', scan_status: 'clean' },
      error: null,
    });
    const client = { rpc } as unknown as SupabaseClient;

    const tooShort = await reviewPartnerDocument(client, {
      documentId: 'doc-1',
      action: 'more_info',
      note: 'blur',
    });
    expect(tooShort.error).toMatch(/min 5 characters/);
    expect(rpc).not.toHaveBeenCalled();

    const ok = await reviewPartnerDocument(client, {
      documentId: 'doc-1',
      action: 'more_info',
      note: 'Image is blurry, please upload clearer scan.',
    });
    expect(ok.error).toBeNull();
    expect(ok.data?.status).toBe('under_review');
    expect(rpc).toHaveBeenCalledWith('review_partner_document', {
      p_document_id: 'doc-1',
      p_action: 'more_info',
      p_note: 'Image is blurry, please upload clearer scan.',
    });
  });

  it('propagates RPC failure cleanly without silently succeeding', async () => {
    const rpc = vi.fn().mockResolvedValue({
      data: null,
      error: { message: 'Only authorised PLAZ reviewers may review partner documents.' },
    });
    const client = { rpc } as unknown as SupabaseClient;
    const res = await reviewPartnerDocument(client, {
      documentId: 'doc-1',
      action: 'more_info',
      note: 'Please re-upload front side clearly.',
    });
    expect(res.data).toBeNull();
    expect(res.error).toMatch(/authorised/);
  });

  it('enforces safe deep links for partner notifications', () => {
    expect(resolveSafeDeepLink('partner', '/')).toBe('/');
    expect(resolveSafeDeepLink('partner', '/scan')).toBe('/scan');
    expect(resolveSafeDeepLink('partner', 'https://evil.example')).toBeNull();
    expect(resolveSafeDeepLink('partner', 'javascript:alert(1)')).toBeNull();
    expect(resolveSafeDeepLink('partner', '/admin')).toBeNull();
  });

  it('verifies migration 00049 RLS scoping, pending-partner ownership, audit-UUID idempotency, and full rollback', () => {
    const migSqlOnly = MIG_00049.replace(/--.*$/gm, '');
    expect(migSqlOnly).toContain("dp.user_id = (SELECT auth.uid())");
    expect(migSqlOnly).toContain("(storage.foldername(objects.name))[1] = dp.id::text");
    expect(migSqlOnly).not.toContain('current_delivery_partner_id()');
    expect(migSqlOnly).toContain("has_role('ops_manager'::public.plaz_role)");
    expect(migSqlOnly).toContain("[3] = 'partner_docs'");
    expect(migSqlOnly).toContain("[3] = 'seller_docs'");
    expect(migSqlOnly).toContain(
      '[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/originals/partner_docs/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}',
    );
    expect(migSqlOnly).toContain("'deep_link', '/'");
    expect(migSqlOnly).toContain('RETURNING id INTO v_audit_id');
    expect(migSqlOnly).toContain("format('partner_review:%s:%s:%s', v_after.id, v_action, v_audit_id)");
    expect(migSqlOnly).not.toContain('extract(epoch');
    expect(migSqlOnly).not.toMatch(/DISABLE ROW LEVEL SECURITY/i);
    expect(migSqlOnly).not.toMatch(/xjyjxgghrhdrqlkvhzek|service_role/i);

    expect(RB_00049).toContain('DROP POLICY IF EXISTS storage_verif_originals_read');
    expect(RB_00049).toContain('DROP POLICY IF EXISTS storage_partner_docs_upload');
    expect(RB_00049).toContain('CREATE OR REPLACE FUNCTION public.review_partner_document(');
    expect(RB_00049).toContain('CREATE OR REPLACE FUNCTION public.review_delivery_partner(');
    expect(RB_00049).not.toContain('idempotency_key');
    expect(RB_00049).not.toMatch(/DROP TABLE/i);
  });
});

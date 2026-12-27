import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import { createIdempotencyKeyManager, reviewPartnerDocument } from '../src/partner-kyc';
import { reviewDeliveryPartner } from '../src/logistics-ops';

const MIG_00050 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/00050_partner_review_request_idempotency.sql'),
  'utf8'
);
const RB_00050 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/rollback/00050_rollback.sql'),
  'utf8'
);
const MIG_00051 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/00051_security_hardening_p2_remediation.sql'),
  'utf8'
);
const RB_00051 = readFileSync(
  resolve(__dirname, '../../../supabase/migrations/rollback/00051_rollback.sql'),
  'utf8'
);

describe('F12.33.1 application idempotency key lifecycle', () => {
  it('reuses key on retry, isolates changed payloads/targets, and mints new key after completion', () => {
    let seq = 0;
    const mgr = createIdempotencyKeyManager(() => `key-0000-000${++seq}`);

    const sig1 = 'review_delivery_partner:dp-1:more_info:Check doc:';
    const k1 = mgr.getOrCreate(sig1);
    const k1Retry = mgr.getOrCreate(sig1);
    expect(k1Retry).toBe(k1);

    const kDiffNote = mgr.getOrCreate('review_delivery_partner:dp-1:more_info:Different note:');
    expect(kDiffNote).not.toBe(k1);

    const kDiffTarget = mgr.getOrCreate('review_delivery_partner:dp-2:more_info:Check doc:');
    expect(kDiffTarget).not.toBe(k1);

    mgr.complete(sig1);
    const kAfterSuccess = mgr.getOrCreate(sig1);
    expect(kAfterSuccess).not.toBe(k1);
  });

  it('forwards p_idempotency_key on both review RPC helpers when provided', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true, replayed: true }, error: null });
    const client = { rpc } as unknown as SupabaseClient;

    await reviewPartnerDocument(client, {
      documentId: 'doc-1',
      action: 'more_info',
      note: 'Blurry front scan',
      idempotencyKey: 'doc-idem-1234',
    });
    expect(rpc).toHaveBeenCalledWith('review_partner_document', {
      p_document_id: 'doc-1',
      p_action: 'more_info',
      p_note: 'Blurry front scan',
      p_idempotency_key: 'doc-idem-1234',
    });

    await reviewDeliveryPartner(client, {
      partnerId: 'dp-1',
      action: 'more_info',
      note: 'Please verify PIN',
      idempotencyKey: 'dp-idem-5678',
    });
    expect(rpc).toHaveBeenCalledWith('review_delivery_partner', {
      p_partner_id: 'dp-1',
      p_action: 'more_info',
      p_note: 'Please verify PIN',
      p_home_hub_id: null,
      p_idempotency_key: 'dp-idem-5678',
    });
  });

  it('rejects empty, whitespace-only, padded, control-char, or out-of-range idempotency keys without calling RPC', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: null, error: { message: 'Idempotency conflict' } });
    const client = { rpc } as unknown as SupabaseClient;

    for (const badKey of ['', '   ', ' valid-key-123 ', 'short', 'key\nwith-ctrl', 'a'.repeat(129)]) {
      const r1 = await reviewDeliveryPartner(client, {
        partnerId: 'dp-1',
        action: 'more_info',
        note: 'Please verify PIN',
        idempotencyKey: badKey,
      });
      expect(r1.data).toBeNull();
      expect(r1.error).toBeTruthy();

      const r2 = await reviewPartnerDocument(client, {
        documentId: 'doc-1',
        action: 'more_info',
        note: 'Please verify doc',
        idempotencyKey: badKey,
      });
      expect(r2.data).toBeNull();
      expect(r2.error).toBeTruthy();
    }
    expect(rpc).not.toHaveBeenCalled();

    // Undefined key remains allowed (intentional non-idempotent call) and RPC errors propagate.
    const res = await reviewDeliveryPartner(client, {
      partnerId: 'dp-1',
      action: 'more_info',
      note: 'Please verify PIN',
    });
    expect(rpc).toHaveBeenCalledWith('review_delivery_partner', {
      p_partner_id: 'dp-1',
      p_action: 'more_info',
      p_note: 'Please verify PIN',
      p_home_hub_id: null,
    });
    expect(res).toEqual({ data: null, error: 'Idempotency conflict' });
  });

  it('satisfies migration 00050 and 00051 security and rollback contracts', () => {
    expect(MIG_00050).toContain('DROP FUNCTION IF EXISTS public.review_partner_document(UUID, TEXT, TEXT)');
    expect(MIG_00050).toContain('DROP FUNCTION IF EXISTS public.review_delivery_partner(UUID, TEXT, TEXT, UUID)');
    expect(MIG_00050).toContain('REVOKE ALL ON TABLE public.review_request_idempotency FROM PUBLIC, anon, authenticated');
    expect(MIG_00050).toContain('pg_advisory_xact_lock');
    expect(MIG_00050).toContain('extensions.digest');
    expect(MIG_00050).toContain('public.emit_notification(');
    expect(MIG_00050).not.toMatch(/xjyjxgghrhdrqlkvhzek/i);

    expect(RB_00050).toContain('DROP TABLE IF EXISTS public.review_request_idempotency');
    expect(RB_00050).toContain('CREATE OR REPLACE FUNCTION public.review_partner_document(');
    expect(RB_00050).toContain('CREATE OR REPLACE FUNCTION public.review_delivery_partner(');

    expect(MIG_00051).toContain('Delivery partners cannot review or approve their own documents.');
    expect(MIG_00051).toContain('Delivery partners cannot review or approve their own partner account.');
    expect(MIG_00051).toContain('Idempotency key must not be empty or whitespace-only.');
    expect(MIG_00051).toContain('chk_lab_reports_approved_clean');
    expect(MIG_00051).toContain('chk_seller_media_approved_clean');
    expect(MIG_00051).toContain('chk_product_images_approved_clean');
    expect(MIG_00051).toContain('chk_order_evidence_visible_clean');
    expect(MIG_00051).not.toMatch(/xjyjxgghrhdrqlkvhzek/i);

    expect(RB_00051).toContain('DROP CONSTRAINT IF EXISTS chk_lab_reports_approved_clean');
    expect(RB_00051).toContain('DROP CONSTRAINT IF EXISTS chk_order_evidence_visible_clean');
    expect(RB_00051).toContain('CREATE OR REPLACE FUNCTION public.review_partner_document(');
    expect(RB_00051).toContain('CREATE OR REPLACE FUNCTION public.review_delivery_partner(');
  });
});

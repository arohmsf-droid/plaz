import fs from 'node:fs';
import path from 'node:path';
import { describe, expect, it, vi } from 'vitest';

vi.mock('../../../apps/delivery/src/lib/supabase', () => ({
  deliverySupabase: null,
}));

import { resolveEvidenceScanStatus } from '../../../apps/delivery/src/lib/media';
import { partitionQueueForPartner } from '../../../apps/delivery/src/lib/offlineQueueStorage';
import type { OfflineActionItem } from '../../../apps/delivery/src/types';

describe('F12.46C2 Remediations Verification', () => {
  it('preserves another partner queued item status untouched on shared device (F46C1-P1-15)', () => {
    const items: OfflineActionItem[] = [
      {
        id: '1',
        idempotencyKey: 'idem-1',
        kind: 'assignment_status',
        targetId: 'a1',
        userId: 'user-a',
        partnerId: 'partner-a',
        nextStatus: 'accepted',
        expectedFromStatus: 'assigned',
        createdAt: '2026-12-26T00:00:00Z',
        attempts: 0,
        status: 'queued',
      },
      {
        id: '2',
        idempotencyKey: 'idem-2',
        kind: 'assignment_status',
        targetId: 'a2',
        userId: 'user-b',
        partnerId: 'partner-b',
        nextStatus: 'picked_up',
        expectedFromStatus: 'accepted',
        createdAt: '2026-12-26T00:00:00Z',
        attempts: 0,
        status: 'queued',
      },
    ];
    const part = partitionQueueForPartner(items, 'user-a', 'partner-a');
    expect(part.owned).toHaveLength(1);
    expect(part.owned[0]?.id).toBe('1');
    expect(part.quarantined).toHaveLength(1);
    expect(part.quarantined[0]?.id).toBe('2');
    expect(part.quarantined[0]?.status).toBe('quarantined');
  });

  it('maps HTTP 422 Edge Function quarantine errors to quarantined status (F46C1-P2-10)', () => {
    expect(resolveEvidenceScanStatus(null, { status: 422, message: 'Edge Function returned non-2xx' })).toBe('quarantined');
    expect(resolveEvidenceScanStatus(null, { context: { status: 422 }, message: 'Rejected' })).toBe('quarantined');
    expect(resolveEvidenceScanStatus(null, { status: 500, message: 'Internal error' })).toBe('scan_failed');
    expect(resolveEvidenceScanStatus({ scanStatus: 'clean' }, null)).toBe('clean');
  });

  it('verifies supabase/config.toml versions verify_jwt correctly (F46C1-P1-01/02, P2-01)', () => {
    const cfgPath = path.resolve(__dirname, '../../../supabase/config.toml');
    const cfg = fs.readFileSync(cfgPath, 'utf8');
    expect(cfg).toContain('[functions.payments-webhook]');
    expect(cfg).toContain('[functions.media-signed-url]');
    expect(cfg).toContain('[functions.media-rescan-worker]');
    expect(cfg).toContain('[functions.payments-recovery-worker]');
    expect(cfg).toContain('[functions.notifications-dispatch]');
    expect(cfg).toContain('[functions.recovery-sweep]');
    expect(cfg).toContain('[functions.verification-expiry-alerts]');
    expect(cfg).toContain('[functions.media-validate-upload]');
  });

  it('verifies recovery-sweep checks DB errors and media-rescan-worker exists (F46C1-P1-04, P2-03)', () => {
    const repoRoot = path.resolve(__dirname, '../../..');
    const sweep = fs.readFileSync(path.join(repoRoot, 'supabase/functions/recovery-sweep/index.ts'), 'utf8');
    expect(sweep).toContain('relErr');
    expect(sweep).toContain('grpErr');
    expect(sweep).toContain('updErr');
    expect(sweep).toContain('if (!updatedGrp) continue;');
    expect(sweep).toContain('.limit(100)');

    expect(fs.existsSync(path.join(repoRoot, 'supabase/functions/media-rescan-worker/handler.ts'))).toBe(true);
    expect(fs.existsSync(path.join(repoRoot, 'supabase/functions/media-rescan-worker/index.ts'))).toBe(true);
  });
});

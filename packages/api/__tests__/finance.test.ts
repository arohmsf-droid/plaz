import { describe, expect, it, vi } from 'vitest';
import type { SupabaseClient } from '@supabase/supabase-js';
import {
  escapeSafeCsvCell,
  verifyGatewayGrossToNet,
  verifySellerSettlementIntegrity,
} from '../src/finance';

describe('Batch F5 finance helpers', () => {
  it('neutralizes spreadsheet formula injection in CSV cells', () => {
    expect(escapeSafeCsvCell('=CMD("calc")')).toBe(`"'=CMD(""calc"")"`);
    expect(escapeSafeCsvCell('+100')).toBe(`"'+100"`);
    expect(escapeSafeCsvCell('-50')).toBe(`"'-50"`);
    expect(escapeSafeCsvCell('@SUM(A1)')).toBe(`"'@SUM(A1)"`);
    expect(escapeSafeCsvCell('\t=1+1')).toBe(`"'\t=1+1"`);
    expect(escapeSafeCsvCell('\r=1+1')).toBe(`"'\r=1+1"`);
    expect(escapeSafeCsvCell('normal text')).toBe('"normal text"');
  });

  it('validates inputs before calling gross-to-net and settlement RPCs', async () => {
    const rpc = vi.fn();
    expect((await verifyGatewayGrossToNet({ rpc } as unknown as SupabaseClient, '   ')).error).toMatch(/batchId/);
    expect((await verifyGatewayGrossToNet({ rpc } as unknown as SupabaseClient, 'b1', Number.NaN)).error).toMatch(/finite/);
    expect((await verifySellerSettlementIntegrity({ rpc } as unknown as SupabaseClient, '')).error).toMatch(/settlementId/);
    expect(rpc).not.toHaveBeenCalled();
  });

  it('invokes verify_gateway_gross_to_net with exact arguments', async () => {
    const rpc = vi.fn().mockResolvedValue({ data: { ok: true, balanced: true, variance_inr: 0 }, error: null });
    const res = await verifyGatewayGrossToNet({ rpc } as unknown as SupabaseClient, 'b-1', 5);
    expect(res.error).toBeNull();
    expect(res.data?.balanced).toBe(true);
    expect(rpc).toHaveBeenCalledWith('verify_gateway_gross_to_net', { p_batch_id: 'b-1', p_adjustments_inr: 5 });
  });
});

import { describe, expect, it } from 'vitest';
import { fetchFinanceOverviewSummary } from '../src/finance';

function createPagedMockSupabase(totalRows: number, pageCounter?: Record<string, number>) {
  return {
    from(table: string) {
      return {
        select() {
          return {
            order() {
              return {
                async range(from: number, to: number) {
                  if (pageCounter) {
                    pageCounter[table] = (pageCounter[table] ?? 0) + 1;
                  }
                  if (from >= totalRows) return { data: [], error: null };
                  const count = Math.min(to - from + 1, totalRows - from);
                  const data = Array.from({ length: count }, (_, idx) => {
                    if (table === 'gateway_settlement_batches') {
                      return {
                        gross_captured_inr: 100,
                        gateway_fee_inr: 2,
                        gateway_tax_inr: 0.36,
                        refunds_inr: 0,
                        net_settled_inr: 97.64,
                      };
                    }
                    if (table === 'refunds') {
                      return { status: 'completed', amount_inr: 10 };
                    }
                    if (table === 'seller_settlements') {
                      return { status: idx === 0 ? 'on_hold' : 'approved', net_payout_inr: 50 };
                    }
                    return { status: 'open', severity: idx % 2 === 0 ? 'critical' : 'warning' };
                  });
                  return { data, error: null };
                },
              };
            },
          };
        },
      };
    },
  };
}

describe('F12.46C5/C6 finance overview pagination', () => {
  it('accurately sums 750 rows per table across multiple pages with truncated=false', async () => {
    const mock = createPagedMockSupabase(750);
    const res = await fetchFinanceOverviewSummary(mock as never);
    expect(res.error).toBeNull();
    expect(res.data).not.toBeNull();
    expect(res.data?.truncated).toBe(false);
    expect(res.data?.grossCapturedInr).toBe(75000);
    expect(res.data?.gatewayFeeInr).toBe(1500);
    expect(res.data?.gatewayTaxInr).toBe(270);
    expect(res.data?.netSettledInr).toBe(73230);
    expect(res.data?.refundsByStatus.completed).toEqual({ count: 750, amountInr: 7500 });
    expect(res.data?.sellerPayableInr).toBe(37500);
    expect(res.data?.openExceptionsCount).toBe(750);
  });

  it('stops after exactly 20 full pages (10,000 rows) and flags truncated=true without a 21st request', async () => {
    const pageCounts: Record<string, number> = {};
    const mock = createPagedMockSupabase(10_500, pageCounts);
    const res = await fetchFinanceOverviewSummary(mock as never);
    expect(res.error).toBeNull();
    expect(res.data?.truncated).toBe(true);
    expect(pageCounts.gateway_settlement_batches).toBe(20);
    expect(pageCounts.refunds).toBe(20);
    expect(pageCounts.seller_settlements).toBe(20);
    expect(pageCounts.reconciliation_exceptions).toBe(20);
    expect(res.data?.grossCapturedInr).toBe(1_000_000);
    expect(res.data?.openExceptionsCount).toBe(10_000);
  });
});

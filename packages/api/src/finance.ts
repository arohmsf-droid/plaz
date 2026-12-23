import type { SupabaseClient } from '@supabase/supabase-js';
import type { ApiResult } from './marketplace';

export interface GrossToNetResult {
  ok: boolean;
  batch_id: string;
  batch_reference: string;
  gross_captured_inr: number;
  gateway_fee_inr: number;
  gateway_tax_inr: number;
  refunds_inr: number;
  adjustments_inr: number;
  expected_net_inr: number;
  actual_net_settled_inr: number;
  variance_inr: number;
  balanced: boolean;
}

export interface SettlementIntegrityResult {
  ok: boolean;
  settlement_id: string;
  settlement_number: string;
  status: string;
  items_count: number;
  net_payout_inr: number;
  payout_verified: boolean;
  header_matches_items: boolean;
  negative_properly_held: boolean;
  refunds_deducted_inr: number;
  items_refund_deducted_inr: number;
  eligible_for_release: boolean;
}

export interface FinanceOverviewSummary {
  grossCapturedInr: number;
  gatewayFeeInr: number;
  gatewayTaxInr: number;
  refundsInBatchesInr: number;
  netSettledInr: number;
  refundsByStatus: Record<string, { count: number; amountInr: number }>;
  sellerPayableInr: number;
  heldSettlementsCount: number;
  openExceptionsCount: number;
  criticalExceptionsCount: number;
}

/** Escapes CSV values and neutralizes spreadsheet formula injection (=, +, -, @, \t, \r). */
export function escapeSafeCsvCell(value: unknown): string {
  let str = value === null || value === undefined ? '' : String(value);
  if (/^[=+\-@\t\r]/.test(str)) {
    str = `'${str}`;
  }
  return `"${str.replaceAll('"', '""')}"`;
}

export async function verifyGatewayGrossToNet(
  supabase: SupabaseClient,
  batchId: string,
  adjustmentsInr = 0,
): Promise<ApiResult<GrossToNetResult>> {
  if (!batchId.trim()) return { data: null, error: 'batchId is required.' };
  if (!Number.isFinite(adjustmentsInr)) return { data: null, error: 'adjustmentsInr must be finite.' };
  const { data, error } = await supabase.rpc('verify_gateway_gross_to_net', {
    p_batch_id: batchId.trim(),
    p_adjustments_inr: adjustmentsInr,
  });
  if (error) return { data: null, error: error.message };
  return { data: data as GrossToNetResult, error: null };
}

export async function verifySellerSettlementIntegrity(
  supabase: SupabaseClient,
  settlementId: string,
): Promise<ApiResult<SettlementIntegrityResult>> {
  if (!settlementId.trim()) return { data: null, error: 'settlementId is required.' };
  const { data, error } = await supabase.rpc('verify_seller_settlement_integrity', {
    p_settlement_id: settlementId.trim(),
  });
  if (error) return { data: null, error: error.message };
  return { data: data as SettlementIntegrityResult, error: null };
}

export async function fetchFinanceOverviewSummary(
  supabase: SupabaseClient,
): Promise<ApiResult<FinanceOverviewSummary>> {
  const [batchesRes, refundsRes, settlesRes, excRes] = await Promise.all([
    supabase
      .from('gateway_settlement_batches')
      .select('gross_captured_inr, gateway_fee_inr, gateway_tax_inr, refunds_inr, net_settled_inr')
      .limit(500),
    supabase.from('refunds').select('status, amount_inr').limit(500),
    supabase.from('seller_settlements').select('status, net_payout_inr').limit(500),
    supabase.from('reconciliation_exceptions').select('status, severity').limit(500),
  ]);

  const firstErr = batchesRes.error ?? refundsRes.error ?? settlesRes.error ?? excRes.error;
  if (firstErr) return { data: null, error: firstErr.message };

  let grossCapturedInr = 0;
  let gatewayFeeInr = 0;
  let gatewayTaxInr = 0;
  let refundsInBatchesInr = 0;
  let netSettledInr = 0;
  for (const b of batchesRes.data ?? []) {
    grossCapturedInr += Number(b.gross_captured_inr ?? 0);
    gatewayFeeInr += Number(b.gateway_fee_inr ?? 0);
    gatewayTaxInr += Number(b.gateway_tax_inr ?? 0);
    refundsInBatchesInr += Number(b.refunds_inr ?? 0);
    netSettledInr += Number(b.net_settled_inr ?? 0);
  }

  const refundsByStatus: Record<string, { count: number; amountInr: number }> = {};
  for (const r of refundsRes.data ?? []) {
    const st = String(r.status ?? 'unknown');
    refundsByStatus[st] = refundsByStatus[st] ?? { count: 0, amountInr: 0 };
    refundsByStatus[st].count += 1;
    refundsByStatus[st].amountInr += Number(r.amount_inr ?? 0);
  }

  let sellerPayableInr = 0;
  let heldSettlementsCount = 0;
  for (const s of settlesRes.data ?? []) {
    if (s.status === 'on_hold') heldSettlementsCount += 1;
    if (s.status !== 'paid' && s.status !== 'cancelled') {
      sellerPayableInr += Number(s.net_payout_inr ?? 0);
    }
  }

  let openExceptionsCount = 0;
  let criticalExceptionsCount = 0;
  for (const ex of excRes.data ?? []) {
    if (ex.status === 'open' || ex.status === 'investigating') {
      openExceptionsCount += 1;
      if (ex.severity === 'critical') criticalExceptionsCount += 1;
    }
  }

  return {
    data: {
      grossCapturedInr: Number(grossCapturedInr.toFixed(2)),
      gatewayFeeInr: Number(gatewayFeeInr.toFixed(2)),
      gatewayTaxInr: Number(gatewayTaxInr.toFixed(2)),
      refundsInBatchesInr: Number(refundsInBatchesInr.toFixed(2)),
      netSettledInr: Number(netSettledInr.toFixed(2)),
      refundsByStatus,
      sellerPayableInr: Number(sellerPayableInr.toFixed(2)),
      heldSettlementsCount,
      openExceptionsCount,
      criticalExceptionsCount,
    },
    error: null,
  };
}

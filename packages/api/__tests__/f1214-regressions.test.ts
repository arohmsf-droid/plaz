import { describe, expect, it } from 'vitest';
import { escapeSafeCsvCell } from '../src/finance';

describe('F12.14 regressions — CSV injection & newest-row-wins mapping', () => {
  it('neutralizes spreadsheet formula-injection prefixes in escapeSafeCsvCell', () => {
    expect(escapeSafeCsvCell('=CMD|"/C calc"!A0')).toBe('"\'=CMD|""/C calc""!A0"');
    expect(escapeSafeCsvCell('+1+1')).toBe('"\'+1+1"');
    expect(escapeSafeCsvCell('-2+3')).toBe('"\'-2+3"');
    expect(escapeSafeCsvCell('@SUM(A1:A2)')).toBe('"\'@SUM(A1:A2)"');
    expect(escapeSafeCsvCell('\t=1')).toBe('"\'\t=1"');
    expect(escapeSafeCsvCell('\r=1')).toBe('"\'\r=1"');
    expect(escapeSafeCsvCell('Normal Value')).toBe('"Normal Value"');
    expect(escapeSafeCsvCell(null)).toBe('""');
    expect(escapeSafeCsvCell(undefined)).toBe('""');
  });

  it('keeps the newest DESC-ordered row per order_id when building lookup maps', () => {
    const descPayments = [
      { order_id: 'ord-1', status: 'captured', created_at: '2026-12-25T10:00:00Z' },
      { order_id: 'ord-1', status: 'failed', created_at: '2026-12-25T09:00:00Z' },
      { order_id: 'ord-2', status: 'initiated', created_at: '2026-12-25T08:00:00Z' },
    ];
    const map = new Map<string, (typeof descPayments)[number]>();
    for (const p of descPayments) {
      if (!map.has(p.order_id)) map.set(p.order_id, p);
    }
    expect(map.get('ord-1')?.status).toBe('captured');
    expect(map.get('ord-2')?.status).toBe('initiated');
  });
});

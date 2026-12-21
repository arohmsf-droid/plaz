'use client';

import { useState } from 'react';
import { CalendarClock } from 'lucide-react';
import { buildProductionSheetRollup, evaluateOfferReservation } from '@plaz/business-logic';

export function OfferCapacitySimulator() {
  const [totalKg, setTotalKg] = useState(10);
  const [confirmedKg, setConfirmedKg] = useState(6.5);
  const [reservedKg, setReservedKg] = useState(2);
  const [packSizeKg, setPackSizeKg] = useState(0.5);
  const [unitsReq, setUnitsReq] = useState(2);
  const [pastDeadline, setPastDeadline] = useState(false);

  const check = evaluateOfferReservation(
    {
      status: 'open',
      baseUnit: 'kg',
      totalCapacityBase: totalKg,
      reservedCapacityBase: reservedKg,
      confirmedCapacityBase: confirmedKg,
      customerOrderDeadlineIso: pastDeadline
        ? '2020-01-01T00:00:00Z'
        : '2099-12-31T23:59:59Z',
    },
    { packSizeBase: packSizeKg, unitsRequested: unitsReq, minOrderQty: 1, maxOrderQty: 50 },
    new Date(),
  );

  const sheet = buildProductionSheetRollup([
    { variantLabel: '250g pack', packSizeBase: 0.25, units: 10 },
    { variantLabel: '500g pack', packSizeBase: 0.5, units: 8 },
  ]);

  return (
    <div className="plaz-panel space-y-4 p-5">
      <div className="flex items-center gap-2 text-sm font-semibold text-white">
        <CalendarClock className="h-4 w-4 text-sky-400" />
        <span>Dated Offer Capacity &amp; Pack Conversion Check (§6)</span>
      </div>
      <div className="grid gap-3 text-xs sm:grid-cols-3 lg:grid-cols-6">
        <label className="text-slate-300">
          <span className="text-slate-400">Total (kg)</span>
          <input type="number" step="0.25" value={totalKg} onChange={(e) => setTotalKg(Number(e.target.value) || 0)} className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2 py-1 text-white" />
        </label>
        <label className="text-slate-300">
          <span className="text-slate-400">Confirmed (kg)</span>
          <input type="number" step="0.25" value={confirmedKg} onChange={(e) => setConfirmedKg(Number(e.target.value) || 0)} className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2 py-1 text-white" />
        </label>
        <label className="text-slate-300">
          <span className="text-slate-400">Reserved (kg)</span>
          <input type="number" step="0.25" value={reservedKg} onChange={(e) => setReservedKg(Number(e.target.value) || 0)} className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2 py-1 text-white" />
        </label>
        <label className="text-slate-300">
          <span className="text-slate-400">Pack Size</span>
          <select value={packSizeKg} onChange={(e) => setPackSizeKg(Number(e.target.value))} className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2 py-1 text-white">
            <option value={0.25}>250g (0.25 kg)</option>
            <option value={0.5}>500g (0.50 kg)</option>
            <option value={1}>1kg (1.00 kg)</option>
          </select>
        </label>
        <label className="text-slate-300">
          <span className="text-slate-400">Units Requested</span>
          <input type="number" min={1} value={unitsReq} onChange={(e) => setUnitsReq(Number(e.target.value) || 1)} className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-950/70 px-2 py-1 text-white" />
        </label>
        <label className="flex items-center gap-2 self-end pb-1 text-slate-200">
          <input type="checkbox" checked={pastDeadline} onChange={(e) => setPastDeadline(e.target.checked)} />
          Past cutoff
        </label>
      </div>

      <div
        className={`rounded-lg border p-3 text-xs ${
          check.allowed
            ? 'border-emerald-400/35 bg-emerald-500/10 text-emerald-100'
            : 'border-red-400/35 bg-red-500/10 text-red-100'
        }`}
      >
        {check.allowed
          ? `ALLOWED — Reserves ${check.requiredBase} kg (${check.remainingBase - check.requiredBase} kg remaining after checkout).`
          : `BLOCKED — ${check.reason}`}
      </div>
      <div className="text-[11px] text-slate-400">
        Sample production rollup engine check: 10×250g + 8×500g ={' '}
        <strong className="text-slate-200">{sheet.totalBaseQuantity} kg</strong> total prep quantity.
      </div>
    </div>
  );
}

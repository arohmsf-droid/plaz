'use client';

import { useState } from 'react';
import { Calculator } from 'lucide-react';
import type { DeliveryScope } from '@plaz/types';
import { calculateLogisticsCost } from '@plaz/business-logic';

export function LogisticsSimulator() {
  const [scope, setScope] = useState<DeliveryScope>('interstate');
  const [actualWeightKg, setActualWeightKg] = useState(2.5);
  const [lengthCm, setLengthCm] = useState(30);
  const [widthCm, setWidthCm] = useState(25);
  const [heightCm, setHeightCm] = useState(20);
  const [distanceKm, setDistanceKm] = useState(180);
  const [requiresColdChain, setRequiresColdChain] = useState(true);
  const [baseFeeInr, setBaseFeeInr] = useState(40);
  const [perKgRateInr, setPerKgRateInr] = useState(18);
  const [perKmRateInr, setPerKmRateInr] = useState(0.25);
  const [hubHandlingFeeInr, setHubHandlingFeeInr] = useState(25);
  const [lastMileBaseFeeInr, setLastMileBaseFeeInr] = useState(35);
  const [coldChainSurchargeInr, setColdChainSurchargeInr] = useState(50);
  const [plazSubsidyPct, setPlazSubsidyPct] = useState(20);
  const [sellerSharePct, setSellerSharePct] = useState(30);

  let error: string | null = null;
  let result = null;
  try {
    result = calculateLogisticsCost(
      {
        id: 'simulator',
        name: 'Interactive Simulator Input',
        scope,
        categoryId: null,
        baseFeeInr,
        perKgRateInr,
        perKmRateInr,
        volumetricDivisor: 5000,
        hubHandlingFeeInr,
        lastMileBaseFeeInr,
        coldChainSurchargeInr,
        plazSubsidyRatio: plazSubsidyPct / 100,
        sellerShareRatio: sellerSharePct / 100,
        minChargeInr: 0,
        maxChargeInr: null,
        isActive: true,
        effectiveFrom: new Date().toISOString(),
        effectiveUntil: null,
      },
      { actualWeightKg, lengthCm, widthCm, heightCm, distanceKm, requiresColdChain },
    );
  } catch (e) {
    error = (e as Error).message;
  }

  const numInput = (
    label: string,
    val: number,
    set: (n: number) => void,
    step = '1',
  ) => (
    <label className="block text-[11px] text-slate-300">
      <span className="mb-1 block text-slate-400">{label}</span>
      <input
        type="number"
        min={0}
        step={step}
        value={val}
        onChange={(e) => set(Number(e.target.value) || 0)}
        className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-xs text-white outline-none focus:border-sky-400"
      />
    </label>
  );

  return (
    <div className="plaz-panel p-5">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Calculator className="h-4 w-4 text-sky-400" />
          <h2 className="text-sm font-semibold text-white">
            Logistics Pricing Engine Simulator (Live Calculation)
          </h2>
        </div>
        <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
          Powered by @plaz/business-logic
        </span>
      </div>
      <p className="mb-4 text-xs text-slate-400">
        Adjust rule inputs below to model delivery economics. Production rates are read from{' '}
        <code className="text-slate-300">public.logistics_rate_rules</code> — zero prices are
        hardcoded.
      </p>

      <div className="grid gap-3 sm:grid-cols-3 lg:grid-cols-5">
        <label className="block text-[11px] text-slate-300">
          <span className="mb-1 block text-slate-400">Scope</span>
          <select
            value={scope}
            onChange={(e) => setScope(e.target.value as DeliveryScope)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-xs text-white outline-none focus:border-sky-400"
          >
            <option value="same_city">Same City</option>
            <option value="same_state">Same State</option>
            <option value="interstate">Interstate</option>
          </select>
        </label>
        {numInput('Actual Weight (kg)', actualWeightKg, setActualWeightKg, '0.1')}
        {numInput('Length (cm)', lengthCm, setLengthCm)}
        {numInput('Width (cm)', widthCm, setWidthCm)}
        {numInput('Height (cm)', heightCm, setHeightCm)}
        {numInput('Distance (km)', distanceKm, setDistanceKm)}
        {numInput('Base Fee (₹)', baseFeeInr, setBaseFeeInr)}
        {numInput('Per kg Rate (₹)', perKgRateInr, setPerKgRateInr)}
        {numInput('Per km Rate (₹)', perKmRateInr, setPerKmRateInr, '0.05')}
        {numInput('Hub Handling (₹)', hubHandlingFeeInr, setHubHandlingFeeInr)}
        {numInput('Last-Mile Fee (₹)', lastMileBaseFeeInr, setLastMileBaseFeeInr)}
        {numInput('Cold-Chain Fee (₹)', coldChainSurchargeInr, setColdChainSurchargeInr)}
        {numInput('PLAZ Subsidy (%)', plazSubsidyPct, setPlazSubsidyPct)}
        {numInput('Seller Share (%)', sellerSharePct, setSellerSharePct)}
        <label className="flex items-center gap-2 self-end pb-1.5 text-xs text-slate-200">
          <input
            type="checkbox"
            checked={requiresColdChain}
            onChange={(e) => setRequiresColdChain(e.target.checked)}
            className="h-4 w-4 rounded border-white/20 bg-plaz-navy-950"
          />
          Cold-chain required
        </label>
      </div>

      {error && (
        <div className="mt-4 rounded-lg border border-red-400/35 bg-red-500/15 px-3 py-2 text-xs text-red-100">
          {error}
        </div>
      )}

      {result && (
        <div className="mt-5 grid gap-3 border-t border-white/10 pt-4 sm:grid-cols-2 lg:grid-cols-5">
          {[
            { label: 'Volumetric Wt', value: `${result.volumetricWeightKg} kg` },
            { label: 'Chargeable Wt', value: `${result.chargeableWeightKg} kg` },
            { label: 'Gross Cost', value: `₹${result.grossLogisticsCostInr.toFixed(2)}` },
            { label: 'PLAZ Subsidy', value: `₹${result.plazSubsidyInr.toFixed(2)}` },
            { label: 'Seller Share', value: `₹${result.sellerShareInr.toFixed(2)}` },
          ].map((stat) => (
            <div
              key={stat.label}
              className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3"
            >
              <div className="text-[10px] uppercase tracking-wider text-slate-400">
                {stat.label}
              </div>
              <div className="mt-1 text-base font-semibold text-white">{stat.value}</div>
            </div>
          ))}
          <div className="rounded-lg border border-sky-400/35 bg-sky-500/10 p-3 sm:col-span-2 lg:col-span-5">
            <div className="flex flex-wrap items-center justify-between gap-2">
              <span className="text-xs font-medium text-sky-200">
                Final Customer Delivery Charge (Gross − PLAZ Subsidy − Seller Share)
              </span>
              <span className="text-xl font-bold text-white">
                ₹{result.customerDeliveryChargeInr.toFixed(2)}
              </span>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

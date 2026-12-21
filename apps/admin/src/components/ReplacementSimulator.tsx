'use client';

import { useState } from 'react';
import { RefreshCcw, ShieldAlert, ShieldCheck } from 'lucide-react';
import type { ProductTagTier } from '@plaz/types';
import { evaluateEquivalentReplacement } from '@plaz/business-logic';

export function ReplacementSimulator() {
  const [reqTag, setReqTag] = useState<'base' | 'gold'>('gold');
  const [reqOrganic, setReqOrganic] = useState(true);
  const [consented, setConsented] = useState(true);
  const [reqPrice, setReqPrice] = useState(250);
  const [reqDate, setReqDate] = useState('2026-12-22');

  const [candTags, setCandTags] = useState<ProductTagTier[]>(['base', 'gold', 'organic']);
  const [candPrice, setCandPrice] = useState(250);
  const [candDate, setCandDate] = useState('2026-12-22');
  const [candExact, setCandExact] = useState(true);
  const [candAccepted, setCandAccepted] = useState(true);
  const [candPackMatch, setCandPackMatch] = useState(true);

  const toggleTag = (t: ProductTagTier) =>
    setCandTags((prev) => (prev.includes(t) ? prev.filter((x) => x !== t) : [...prev, t]));

  const res = evaluateEquivalentReplacement(
    {
      productId: 'prod-sim',
      requiredTagTier: reqTag,
      requiresOrganicEvidence: reqOrganic,
      customerPriceInr: reqPrice,
      quantity: 2,
      packLabel: '500g',
      isExactSpecMatchRequired: true,
      committedFulfilmentDate: reqDate,
      customerConsentedAutoReplace: consented,
    },
    {
      sellerId: 'seller-b',
      offerId: 'offer-b',
      isSellerApprovedAndServiceable: true,
      isExactProductSpecMatch: candExact,
      activeTags: candTags,
      hasValidOrganicEvidence: candTags.includes('organic'),
      priceInr: candPrice,
      availableUnitsForPack: 10,
      packLabel: candPackMatch ? '500g' : '400g',
      supportsExactCustomPack: false,
      fulfilmentDate: candDate,
      sellerExplicitlyAccepted: candAccepted,
      reliabilityScore: 95,
      avgAcceptanceMinutes: 4,
      isCustomPackFriendly: true,
      estimatedLogisticsCostInr: 40,
    },
  );

  return (
    <div className="plaz-panel space-y-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <RefreshCcw className="h-4 w-4 text-sky-400" />
          <span>7-Rule Equivalent Replacement Simulator (§8)</span>
        </div>
        <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
          5–10 Min Recovery Engine
        </span>
      </div>

      <div className="grid gap-4 md:grid-cols-2">
        <div className="space-y-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3.5 text-xs">
          <div className="font-semibold text-slate-200">Original Order Requirement</div>
          <div className="grid grid-cols-2 gap-2">
            <label>
              <span className="text-slate-400">Required Tag</span>
              <select
                value={reqTag}
                onChange={(e) => setReqTag(e.target.value as 'base' | 'gold')}
                className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-900 px-2 py-1 text-white"
              >
                <option value="base">Base</option>
                <option value="gold">Gold</option>
              </select>
            </label>
            <label>
              <span className="text-slate-400">Price (₹)</span>
              <input
                type="number"
                value={reqPrice}
                onChange={(e) => setReqPrice(Number(e.target.value) || 0)}
                className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-900 px-2 py-1 text-white"
              />
            </label>
            <label className="col-span-2">
              <span className="text-slate-400">Committed Date</span>
              <input
                type="date"
                value={reqDate}
                onChange={(e) => setReqDate(e.target.value)}
                className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-900 px-2 py-1 text-white"
              />
            </label>
          </div>
          <label className="flex items-center gap-2 pt-1 text-slate-200">
            <input type="checkbox" checked={reqOrganic} onChange={(e) => setReqOrganic(e.target.checked)} />
            Requires Organic evidence
          </label>
          <label className="flex items-center gap-2 text-slate-200">
            <input type="checkbox" checked={consented} onChange={(e) => setConsented(e.target.checked)} />
            Customer opted in to auto-replace at checkout
          </label>
        </div>

        <div className="space-y-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3.5 text-xs">
          <div className="font-semibold text-slate-200">Candidate Replacement Seller Offer</div>
          <div className="flex flex-wrap gap-3">
            {(['base', 'gold', 'organic'] as ProductTagTier[]).map((t) => (
              <label key={t} className="flex items-center gap-1.5 text-slate-200">
                <input type="checkbox" checked={candTags.includes(t)} onChange={() => toggleTag(t)} />
                <span className="capitalize">{t}</span>
              </label>
            ))}
          </div>
          <div className="grid grid-cols-2 gap-2">
            <label>
              <span className="text-slate-400">Candidate Price (₹)</span>
              <input
                type="number"
                value={candPrice}
                onChange={(e) => setCandPrice(Number(e.target.value) || 0)}
                className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-900 px-2 py-1 text-white"
              />
            </label>
            <label>
              <span className="text-slate-400">Fulfilment Date</span>
              <input
                type="date"
                value={candDate}
                onChange={(e) => setCandDate(e.target.value)}
                className="mt-1 w-full rounded border border-white/15 bg-plaz-navy-900 px-2 py-1 text-white"
              />
            </label>
          </div>
          <div className="flex flex-wrap gap-3 pt-1">
            <label className="flex items-center gap-1.5 text-slate-200">
              <input type="checkbox" checked={candExact} onChange={(e) => setCandExact(e.target.checked)} />
              Exact Spec
            </label>
            <label className="flex items-center gap-1.5 text-slate-200">
              <input type="checkbox" checked={candPackMatch} onChange={(e) => setCandPackMatch(e.target.checked)} />
              Exact Pack
            </label>
            <label className="flex items-center gap-1.5 text-slate-200">
              <input type="checkbox" checked={candAccepted} onChange={(e) => setCandAccepted(e.target.checked)} />
              Seller Accepted
            </label>
          </div>
        </div>
      </div>

      <div
        className={`rounded-lg border p-3.5 text-xs ${
          res.canAutoReplace
            ? 'border-emerald-400/35 bg-emerald-500/10 text-emerald-100'
            : res.requiresCustomerApproval
              ? 'border-amber-400/35 bg-amber-500/10 text-amber-100'
              : 'border-red-400/35 bg-red-500/10 text-red-100'
        }`}
      >
        <div className="flex items-center gap-2 font-semibold">
          {res.canAutoReplace ? (
            <ShieldCheck className="h-4 w-4 text-emerald-400" />
          ) : (
            <ShieldAlert className="h-4 w-4" />
          )}
          <span>
            {res.canAutoReplace
              ? 'AUTO-REPLACE ALLOWED — All 7 mandatory equivalence & consent rules passed.'
              : res.requiresCustomerApproval
                ? 'CUSTOMER APPROVAL REQUIRED — Offer differs in price, pack, spec, or date.'
                : 'BLOCKED — Silent downgrade, missing evidence, missing consent, or no acceptance.'}
          </span>
        </div>
        {[...res.blockingReasons, ...res.approvalReasons].length > 0 && (
          <ul className="mt-2 list-disc space-y-1 pl-6">
            {[...res.blockingReasons, ...res.approvalReasons].map((m) => (
              <li key={m}>{m}</li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

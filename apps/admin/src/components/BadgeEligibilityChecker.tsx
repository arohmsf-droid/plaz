'use client';

import { useState } from 'react';
import { BadgeCheck, ShieldAlert } from 'lucide-react';
import { evaluateBadgeEligibility } from '@plaz/business-logic';

export function BadgeEligibilityChecker() {
  const [hasRegDoc, setHasRegDoc] = useState(true);
  const [hasLab, setHasLab] = useState(false);
  const [hasInsp, setHasInsp] = useState(true);
  const [hasTrace, setHasTrace] = useState(false);
  const [expiresAt, setExpiresAt] = useState('2027-06-30');

  const result = evaluateBadgeEligibility(
    {
      id: 'plaz-lab-verified',
      code: 'PLAZ_LAB_VERIFIED',
      name: 'Lab Evidence Verified',
      category: 'lab_testing',
      description: 'Requires approved regulatory doc, lab report, and facility inspection.',
      requiresRegulatoryDocument: true,
      requiresLabReport: true,
      requiresFacilityInspection: true,
      validityDays: 180,
      isActive: true,
    },
    {
      hasApprovedRegulatoryDoc: hasRegDoc,
      hasApprovedLabReport: hasLab,
      hasPassedInspection: hasInsp,
      hasVerifiedTraceability: hasTrace,
      evidenceExpiresAt: expiresAt ? `${expiresAt}T23:59:59Z` : null,
    },
  );

  return (
    <div className="plaz-panel p-5">
      <div className="mb-3 flex items-center gap-2">
        <BadgeCheck className="h-4 w-4 text-sky-400" />
        <h2 className="text-sm font-semibold text-white">
          Evidence-Gated Badge Policy Checker
        </h2>
      </div>
      <p className="mb-4 text-xs text-slate-400">
        Demonstrates the policy enforced both in TypeScript and PostgreSQL trigger{' '}
        <code className="text-slate-300">trg_awarded_badges_validate_evidence</code>.
      </p>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
        {[
          { label: 'Approved FSSAI / Reg Doc', value: hasRegDoc, set: setHasRegDoc },
          { label: 'Approved Lab Report', value: hasLab, set: setHasLab },
          { label: 'Passed Inspection', value: hasInsp, set: setHasInsp },
          { label: 'Verified Traceability', value: hasTrace, set: setHasTrace },
        ].map((item) => (
          <label
            key={item.label}
            className="flex items-center gap-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 px-3 py-2 text-xs text-slate-200"
          >
            <input
              type="checkbox"
              checked={item.value}
              onChange={(e) => item.set(e.target.checked)}
              className="h-4 w-4"
            />
            {item.label}
          </label>
        ))}
        <label className="block text-[11px] text-slate-300">
          <span className="mb-1 block text-slate-400">Evidence Expiry Date</span>
          <input
            type="date"
            value={expiresAt}
            onChange={(e) => setExpiresAt(e.target.value)}
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-xs text-white"
          />
        </label>
      </div>

      <div
        className={`mt-4 rounded-lg border p-3 text-xs ${
          result.eligible
            ? 'border-emerald-400/35 bg-emerald-500/10 text-emerald-100'
            : 'border-amber-400/35 bg-amber-500/10 text-amber-100'
        }`}
      >
        <div className="flex items-center gap-2 font-semibold">
          {result.eligible ? (
            <BadgeCheck className="h-4 w-4 text-emerald-400" />
          ) : (
            <ShieldAlert className="h-4 w-4 text-amber-400" />
          )}
          <span>
            {result.eligible
              ? 'ELIGIBLE — Badge may be awarded with linked evidence.'
              : 'BLOCKED — Missing or expired verification evidence.'}
          </span>
        </div>
        {result.missingRequirements.length > 0 && (
          <ul className="mt-2 list-disc space-y-1 pl-6 text-amber-100/90">
            {result.missingRequirements.map((req) => (
              <li key={req}>{req}</li>
            ))}
          </ul>
        )}
      </div>
    </div>
  );
}

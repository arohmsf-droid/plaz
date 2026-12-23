import Link from 'next/link';
import { FileUp } from 'lucide-react';
import { SellerDashboardKPIs } from '@/components/SellerDashboardKPIs';

export default function SellerDashboardPage() {
  return (
    <div className="space-y-6">
      <div className="flex flex-wrap items-end justify-between gap-3">
        <div>
          <h1 className="text-2xl font-semibold text-white">Seller Dashboard</h1>
          <p className="mt-1 text-sm text-slate-400">
            Onboard your business, upload compliance docs, list products, drop off at PLAZ hubs,
            and track settlements.
          </p>
        </div>
        <Link
          href="/seller/kyc"
          className="inline-flex items-center gap-2 rounded-lg bg-emerald-600 px-3.5 py-2 text-xs font-semibold text-white hover:bg-emerald-500"
        >
          <FileUp className="h-4 w-4" />
          Upload KYC / FSSAI
        </Link>
      </div>

      <SellerDashboardKPIs />

      <div className="plaz-panel p-5">
        <h2 className="text-sm font-semibold text-white">Seller Verification Checklist</h2>
        <ol className="mt-3 grid gap-2 text-xs text-slate-300 sm:grid-cols-2">
          <li className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
            1. Complete Business Profile &amp; 14-digit FSSAI license
          </li>
          <li className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
            2. Upload KYC documents to private <code className="text-sky-200">seller-kyc-docs</code>
          </li>
          <li className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
            3. Pass PLAZ facility &amp; hygiene inspection (and optional lab report)
          </li>
          <li className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
            4. Create products, batches &amp; schedule origin hub drop-offs
          </li>
        </ol>
      </div>
    </div>
  );
}

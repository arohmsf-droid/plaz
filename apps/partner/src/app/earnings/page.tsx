import { PartnerLiveData } from '@/components/PartnerLiveData';

export default function PartnerEarningsPage() {
  return (
    <div className="plaz-panel p-6">
      <h1 className="text-lg font-semibold text-white">Partner Earnings &amp; History</h1>
      <p className="mt-2 text-xs text-slate-400">
        Shows assigned trip payouts from <code className="text-slate-200">public.delivery_assignments.partner_payout_inr</code>.
      </p>
      <PartnerLiveData mode="earnings" />
    </div>
  );
}

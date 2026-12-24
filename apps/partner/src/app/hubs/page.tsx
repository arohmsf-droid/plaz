import { PartnerAvailabilityBanner } from '@/components/PartnerAvailabilityBanner';
import { PartnerCustodyWorklist } from '@/components/PartnerCustodyWorklist';
import { PartnerKycPanel } from '@/components/PartnerKycPanel';
import { PartnerLiveData } from '@/components/PartnerLiveData';
import { PartnerOpsSummary } from '@/components/PartnerOpsSummary';

export default function PartnerSubPage() {
  return (
    <div className="space-y-4">
      <PartnerAvailabilityBanner />
      <PartnerOpsSummary />
      <PartnerKycPanel />
      <div className="plaz-panel p-6">
        <h1 className="text-lg font-semibold text-white">Hub Receiving &amp; Manifests</h1>
        <p className="mt-2 text-xs text-slate-400">
          Lists active hubs from <code className="text-slate-200">public.public_collection_hubs</code>{' '}
          and assigned shipments from <code className="text-slate-200">public.delivery_assignments</code>.
        </p>
        <PartnerCustodyWorklist />
        <PartnerLiveData mode="hubs" />
      </div>
    </div>
  );
}

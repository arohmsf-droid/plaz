import { PartnerLiveData } from '@/components/PartnerLiveData';

export default function PartnerSubPage() {
  return (
    <div className="plaz-panel p-6">
      <h1 className="text-lg font-semibold text-white">Hub Receiving &amp; Manifests</h1>
      <p className="mt-2 text-xs text-slate-400">
        Lists active hubs from <code className="text-slate-200">public.public_collection_hubs</code>{' '}
        and assigned shipments from <code className="text-slate-200">public.customer_shipment_summary</code>.
      </p>
      <PartnerLiveData mode="hubs" />
    </div>
  );
}

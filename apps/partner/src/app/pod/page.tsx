import { PartnerAvailabilityBanner } from '@/components/PartnerAvailabilityBanner';
import { PartnerCustodyWorklist } from '@/components/PartnerCustodyWorklist';

export default function PodPage() {
  return (
    <div className="space-y-4">
      <PartnerAvailabilityBanner />
      <div className="plaz-panel p-6">
        <h1 className="text-lg font-semibold text-white">Drop-and-Go Proof of Delivery (POD)</h1>
        <p className="mt-1 text-xs text-slate-400">
          Authoritative POD submission via <code className="text-sky-200">submit_delivery_pod()</code>.
          Requires customer Drop-and-Go authorisation, clean scanned photograph in private bucket{' '}
          <code className="text-sky-200">order-evidence</code>, and valid GPS coordinates.
        </p>
        <PartnerCustodyWorklist />
      </div>
    </div>
  );
}

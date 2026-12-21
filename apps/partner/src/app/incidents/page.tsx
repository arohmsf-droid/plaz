import { OrderEvidenceUploader } from '@/components/OrderEvidenceUploader';

export default function PartnerIncidentsPage() {
  return (
    <div className="space-y-6">
      <div className="plaz-panel p-6">
        <h1 className="text-lg font-semibold text-white">Returns &amp; Incident Reporting</h1>
        <p className="mt-2 text-xs text-slate-400">
          Log missed pickups, damaged items, temperature breaches, or return-to-origin handovers with
          verified photographic evidence in <code className="text-slate-200">order-evidence</code>.
        </p>
      </div>
      <OrderEvidenceUploader defaultStage="damage" title="Upload Damage / Incident Photo or PDF" />
    </div>
  );
}

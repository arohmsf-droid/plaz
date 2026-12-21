export default function PartnerSubPage() {
  return (
    <div className="plaz-panel p-6">
      <h1 className="text-lg font-semibold text-white">Hub Receiving &amp; Manifests</h1>
      <p className="mt-2 text-xs text-slate-400">
        Lists assigned hub handovers and route manifests from <code className="text-slate-200">public.hub_inventory</code>{' '}
        and <code className="text-slate-200">public.logistics_shipments</code> once Supabase Cloud is linked.
      </p>
    </div>
  );
}

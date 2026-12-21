export default function AddressesPage() {
  return (
    <div className="plaz-panel space-y-3 p-6">
      <h1 className="text-xl font-semibold text-white">Delivery Addresses</h1>
      <p className="text-xs text-slate-400">
        PostGIS-enabled Indian addresses (<code className="text-slate-200">public.customer_addresses</code>)
        supporting 6-digit PIN codes and serviceability checks against collection hubs.
      </p>
    </div>
  );
}

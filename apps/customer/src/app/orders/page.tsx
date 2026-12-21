export default function OrdersPage() {
  return (
    <div className="plaz-panel space-y-3 p-6">
      <h1 className="text-xl font-semibold text-white">My Orders &amp; Shipment Tracking</h1>
      <p className="text-xs text-slate-400">
        Displays live 7-step hub-and-spoke tracking (<code className="text-slate-200">public.orders</code> &amp;{' '}
        <code className="text-slate-200">public.logistics_shipments</code>) once signed in against Supabase Cloud.
      </p>
    </div>
  );
}

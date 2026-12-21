export default function SubscriptionsPage() {
  return (
    <div className="plaz-panel space-y-3 p-6">
      <h1 className="text-xl font-semibold text-white">Customer &amp; Product Subscriptions</h1>
      <p className="text-xs text-slate-400">
        Manage recurring milk, dairy, produce deliveries, and free/paid customer plans via{' '}
        <code className="text-slate-200">public.subscription_plans</code>,{' '}
        <code className="text-slate-200">public.subscriptions</code>, and{' '}
        <code className="text-slate-200">public.subscription_orders</code>.
      </p>
    </div>
  );
}

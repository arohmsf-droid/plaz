import Link from 'next/link';
import { Bike, CheckSquare, QrCode, ShieldAlert, Wallet, Warehouse } from 'lucide-react';
import { isSupabaseConfigured } from '@plaz/api';

export default function PartnerHomePage() {
  const connected = isSupabaseConfigured();
  const cards = [
    { href: '/scan', icon: QrCode, title: 'QR / Barcode Custody Scan', desc: 'Pickup, sorting, dispatch & custody transfer logs.' },
    { href: '/hubs', icon: Warehouse, title: 'Hub Receiving & Manifests', desc: 'Confirm hub arrival, temperature & inspection handoff.' },
    { href: '/pod', icon: CheckSquare, title: 'Proof of Delivery (POD)', desc: 'OTP + photo capture & failed delivery reasons.' },
    { href: '/earnings', icon: Wallet, title: 'Earnings & Payouts', desc: 'View completed deliveries and payout summaries.' },
    { href: '/incidents', icon: ShieldAlert, title: 'Returns & Incident Reports', desc: 'Log damage, temp breach, or reverse logistics.' },
  ];

  return (
    <div className="space-y-6">
      <div className="plaz-panel flex flex-wrap items-center justify-between gap-3 p-5">
        <div>
          <h1 className="text-xl font-semibold text-white">Delivery Partner Workspace (§2.3)</h1>
          <p className="mt-1 text-xs text-slate-400">
            Strictly scoped by RLS to tasks assigned to the signed-in partner (<code className="text-slate-300">public.delivery_assignments</code>).
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <Link
            href="/register"
            className="rounded-full border border-white/15 bg-white/5 px-3 py-1 text-xs font-medium text-amber-200 hover:bg-white/10"
          >
            Register as Partner
          </Link>
          <span className="inline-flex items-center gap-1.5 rounded-full border border-amber-400/30 bg-amber-500/10 px-3 py-1 text-xs text-amber-200">
            <Bike className="h-3.5 w-3.5" />
            {connected ? 'Supabase Connected' : 'Awaiting Supabase Cloud'}
          </span>
        </div>
      </div>

      <div className="grid gap-4 sm:grid-cols-2">
        {cards.map((c) => {
          const Icon = c.icon;
          return (
            <Link key={c.href} href={c.href} className="plaz-panel p-5 transition hover:border-amber-400/40">
              <Icon className="h-5 w-5 text-amber-300" />
              <h2 className="mt-3 text-sm font-semibold text-white">{c.title}</h2>
              <p className="mt-1 text-xs text-slate-400">{c.desc}</p>
            </Link>
          );
        })}
      </div>
    </div>
  );
}

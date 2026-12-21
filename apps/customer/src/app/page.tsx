import Link from 'next/link';
import { BadgeCheck, FlaskConical, Leaf, MapPinCheck, ShieldCheck, Truck } from 'lucide-react';
import { isSupabaseConfigured } from '@plaz/api';

const CATEGORIES = [
  {
    slug: 'snacks',
    name: 'Snacks',
    desc: 'Small-batch savory and sweet snacks with documented ingredients.',
    tag: 'FSSAI Verified Sellers',
  },
  {
    slug: 'dairy',
    name: 'Dairy',
    desc: 'Milk, curd, ghee & paneer moved through cold-chain hubs.',
    tag: 'Cold-Chain Handled',
  },
  {
    slug: 'meat',
    name: 'Meat',
    desc: 'Hygienically processed meat & poultry with strict inspection records.',
    tag: 'Hygiene & FSSAI Checked',
  },
  {
    slug: 'fruits-and-vegetables',
    name: 'Fruits & Vegetables',
    desc: 'Fresh local produce with supplier traceability (no unverified organic claims).',
    tag: 'Origin Traceable',
  },
];

export default function CustomerHomePage() {
  const connected = isSupabaseConfigured();

  return (
    <div className="space-y-8">
      <section className="plaz-panel overflow-hidden p-7 sm:p-10">
        <div className="max-w-2xl">
          <span className="inline-flex items-center gap-1.5 rounded-full border border-sky-400/30 bg-sky-500/10 px-3 py-1 text-xs font-medium text-sky-200">
            <BadgeCheck className="h-3.5 w-3.5" />
            Verified Local Products Marketplace
          </span>
          <h1 className="mt-4 text-3xl font-bold tracking-tight text-white sm:text-4xl">
            Know what you buy — backed by real verification evidence.
          </h1>
          <p className="mt-3 text-sm leading-relaxed text-slate-300">
            Every seller on PLAZ goes through document verification, hygiene inspections, and
            collection-hub intake checks. Badges are awarded strictly when approved evidence exists.
          </p>
          <div className="mt-6 flex flex-wrap gap-3">
            <Link
              href="/categories/dairy"
              className="rounded-lg bg-blue-600 px-4 py-2.5 text-sm font-semibold text-white hover:bg-blue-500"
            >
              Browse Categories
            </Link>
            <Link
              href="/subscriptions"
              className="rounded-lg border border-white/15 bg-white/5 px-4 py-2.5 text-sm font-medium text-slate-200 hover:bg-white/10"
            >
              Product Subscriptions
            </Link>
          </div>
        </div>
      </section>

      <section>
        <h2 className="mb-4 text-lg font-semibold text-white">Shop Core Categories</h2>
        <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
          {CATEGORIES.map((cat) => (
            <Link
              key={cat.slug}
              href={`/categories/${cat.slug}`}
              className="plaz-panel group flex flex-col justify-between p-5 transition hover:border-sky-400/45"
            >
              <div>
                <div className="text-base font-semibold text-white group-hover:text-sky-200">
                  {cat.name}
                </div>
                <p className="mt-2 text-xs leading-relaxed text-slate-400">{cat.desc}</p>
              </div>
              <span className="mt-4 inline-flex w-fit rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
                {cat.tag}
              </span>
            </Link>
          ))}
        </div>
      </section>

      <section className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {[
          { icon: ShieldCheck, title: 'FSSAI Checked', desc: 'Regulatory docs tracked with expiry alerts.' },
          { icon: FlaskConical, title: 'Lab Evidence', desc: 'Third-party lab reports linked to badges.' },
          { icon: MapPinCheck, title: 'Traceable Origin', desc: 'Hub-and-spoke custody from seller to door.' },
          { icon: Truck, title: 'Honest Logistics', desc: 'Clear delivery splits with cold-chain support.' },
        ].map((item) => {
          const Icon = item.icon;
          return (
            <div key={item.title} className="plaz-panel p-4">
              <Icon className="h-5 w-5 text-sky-400" />
              <div className="mt-2.5 text-sm font-semibold text-white">{item.title}</div>
              <p className="mt-1 text-xs text-slate-400">{item.desc}</p>
            </div>
          );
        })}
      </section>

      <div className="plaz-panel flex items-start gap-3 p-4 text-xs text-slate-300">
        <Leaf className="mt-0.5 h-4 w-4 shrink-0 text-emerald-400" />
        <span>
          <strong>No unverified claims policy:</strong> PLAZ never labels products organic or
          pesticide-free automatically.{' '}
          {connected
            ? 'Live catalog is connected to Supabase Cloud.'
            : 'Connect Supabase Cloud in apps/customer/.env.local to display approved seller products.'}
        </span>
      </div>
    </div>
  );
}

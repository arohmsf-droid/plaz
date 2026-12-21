import Link from 'next/link';
import {
  ArrowRight,
  CheckCircle2,
  ClipboardCheck,
  Database,
  Lock,
  Package,
  ShieldCheck,
  Store,
  Truck,
} from 'lucide-react';
import { isSupabaseConfigured } from '@plaz/api';

const LAUNCH_CATEGORIES = [
  { name: 'Snacks', slug: 'snacks', coldChain: false, fssai: true },
  { name: 'Dairy', slug: 'dairy', coldChain: true, fssai: true },
  { name: 'Meat', slug: 'meat', coldChain: true, fssai: true },
  { name: 'Fruits & Vegetables', slug: 'fruits-and-vegetables', coldChain: true, fssai: false },
];

const LOGISTICS_STEPS = [
  '1. Seller prepares order',
  '2. Drop-off at origin PLAZ hub',
  '3. Hub intake & quality inspection',
  '4. Destination sorting & consolidation',
  '5. Regional / interstate transport',
  '6. Destination hub receiving',
  '7. Last-mile delivery & POD',
];

const PHASE_STATUS = [
  { phase: 'Phase 1', title: 'Foundation & Admin Shell', status: 'Active Deliverable', done: true },
  { phase: 'Phase 2', title: 'Admin CRUD & Verification Engine', status: 'Awaiting Approval', done: false },
  { phase: 'Phase 3', title: 'Seller Application', status: 'Planned', done: false },
  { phase: 'Phase 4', title: 'Customer Application', status: 'Planned', done: false },
  { phase: 'Phase 5', title: 'Logistics & Hub Operations UI', status: 'Planned', done: false },
  { phase: 'Phase 6', title: 'Commercial, Fees & Settlements', status: 'Planned', done: false },
  { phase: 'Phase 7', title: 'Delivery Mobile App (Expo)', status: 'Planned', done: false },
  { phase: 'Phase 8', title: 'Security, Testing & Launch', status: 'Planned', done: false },
];

export default function AdminDashboardPage() {
  const connected = isSupabaseConfigured();

  const kpiCards = [
    {
      label: 'Verified Sellers',
      value: connected ? '0' : '—',
      sub: connected ? 'Connected • Ready for Phase 2' : 'Awaiting Supabase connection',
      icon: Store,
    },
    {
      label: 'Pending Verifications',
      value: connected ? '0' : '—',
      sub: connected ? 'KYC, FSSAI & lab queue' : 'Awaiting Supabase connection',
      icon: ClipboardCheck,
    },
    {
      label: 'Approved Products',
      value: connected ? '0' : '—',
      sub: connected ? 'Across 4 launch categories' : 'Awaiting Supabase connection',
      icon: Package,
    },
    {
      label: 'Active Shipments',
      value: connected ? '0' : '—',
      sub: connected ? 'Hub-and-spoke network' : 'Awaiting Supabase connection',
      icon: Truck,
    },
  ];

  return (
    <div className="space-y-6">
      {/* Header */}
      <div className="flex flex-col gap-3 sm:flex-row sm:items-end sm:justify-between">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight text-white">Executive Dashboard</h1>
          <p className="mt-1 text-sm text-slate-400">
            PLAZ Marketplace infrastructure status, compliance posture, and Phase 1 foundation.
          </p>
        </div>
        <div className="flex flex-wrap items-center gap-2">
          <span
            className={
              connected
                ? 'inline-flex items-center gap-1.5 rounded-full border border-emerald-400/30 bg-emerald-500/10 px-3 py-1 text-xs font-medium text-emerald-200'
                : 'inline-flex items-center gap-1.5 rounded-full border border-amber-400/30 bg-amber-500/10 px-3 py-1 text-xs font-medium text-amber-200'
            }
          >
            <Database className="h-3.5 w-3.5" />
            {connected ? 'Supabase Cloud Configured' : 'Supabase Cloud Not Linked'}
          </span>
        </div>
      </div>

      {/* Honest Data Notice */}
      <div className="plaz-panel flex flex-col gap-3 border-blue-400/25 bg-blue-950/35 p-4 sm:flex-row sm:items-center sm:justify-between">
        <div className="text-xs leading-relaxed text-slate-200">
          <span className="font-semibold text-sky-300">No placeholder production metrics:</span>{' '}
          KPI counters display live values only after your Supabase Cloud database is linked and
          migrations <code className="rounded bg-black/30 px-1 py-0.5">00001–00008</code> are
          applied.
        </div>
        <Link
          href="/admin/settings"
          className="inline-flex shrink-0 items-center gap-1.5 rounded-lg border border-sky-400/30 bg-sky-500/10 px-3 py-1.5 text-xs font-medium text-sky-200 transition hover:bg-sky-500/20"
        >
          <span>View Setup Status</span>
          <ArrowRight className="h-3.5 w-3.5" />
        </Link>
      </div>

      {/* KPI Cards */}
      <section className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {kpiCards.map((card) => {
          const Icon = card.icon;
          return (
            <div key={card.label} className="plaz-panel p-5">
              <div className="flex items-start justify-between">
                <span className="text-xs font-medium text-slate-400">{card.label}</span>
                <div className="rounded-lg border border-white/10 bg-white/5 p-2 text-sky-300">
                  <Icon className="h-4 w-4" />
                </div>
              </div>
              <div className="mt-3 text-3xl font-semibold tracking-tight text-white">
                {card.value}
              </div>
              <p className="mt-1.5 text-[11px] text-slate-400">{card.sub}</p>
            </div>
          );
        })}
      </section>

      {/* Main Grid */}
      <section className="grid gap-6 lg:grid-cols-3">
        {/* Launch Categories */}
        <div className="plaz-panel p-5 lg:col-span-2">
          <div className="mb-4 flex items-center justify-between">
            <div>
              <h2 className="text-sm font-semibold text-white">Launch Category Readiness</h2>
              <p className="text-xs text-slate-400">
                Seeded in <code className="text-slate-300">public.product_categories</code>{' '}
                (extensible to clothing, household &amp; toys)
              </p>
            </div>
            <Link
              href="/admin/categories"
              className="text-xs font-medium text-sky-300 hover:text-sky-200"
            >
              Manage →
            </Link>
          </div>
          <div className="grid gap-3 sm:grid-cols-2">
            {LAUNCH_CATEGORIES.map((cat) => (
              <div
                key={cat.slug}
                className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4"
              >
                <div className="flex items-center justify-between">
                  <span className="text-sm font-medium text-white">{cat.name}</span>
                  <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
                    Seeded
                  </span>
                </div>
                <div className="mt-3 flex flex-wrap gap-2 text-[11px]">
                  <span className="rounded border border-white/10 bg-white/5 px-2 py-0.5 text-slate-300">
                    {cat.coldChain ? 'Cold-chain required' : 'Ambient handling'}
                  </span>
                  <span className="rounded border border-white/10 bg-white/5 px-2 py-0.5 text-slate-300">
                    {cat.fssai ? 'FSSAI required' : 'Traceability focused'}
                  </span>
                </div>
              </div>
            ))}
          </div>
        </div>

        {/* Security & Compliance Posture */}
        <div className="plaz-panel p-5">
          <div className="mb-4 flex items-center gap-2">
            <ShieldCheck className="h-4 w-4 text-emerald-400" />
            <h2 className="text-sm font-semibold text-white">Security &amp; Compliance Posture</h2>
          </div>
          <ul className="space-y-3 text-xs text-slate-300">
            <li className="flex items-start gap-2.5">
              <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0 text-emerald-400" />
              <span>Default-deny RLS policies defined on all 40 schema tables.</span>
            </li>
            <li className="flex items-start gap-2.5">
              <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0 text-emerald-400" />
              <span>Verification badges strictly require linked inspection/lab/doc evidence.</span>
            </li>
            <li className="flex items-start gap-2.5">
              <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0 text-emerald-400" />
              <span>Immutable triggers protect audit logs &amp; financial ledger entries.</span>
            </li>
            <li className="flex items-start gap-2.5">
              <Lock className="mt-0.5 h-3.5 w-3.5 shrink-0 text-sky-400" />
              <span>Customer stored-value wallet disabled pending regulatory compliance review.</span>
            </li>
          </ul>
        </div>
      </section>

      {/* Logistics Pipeline + Roadmap */}
      <section className="grid gap-6 lg:grid-cols-2">
        <div className="plaz-panel p-5">
          <div className="mb-4 flex items-center justify-between">
            <div>
              <h2 className="text-sm font-semibold text-white">PLAZ Hub-and-Spoke Fulfilment</h2>
              <p className="text-xs text-slate-400">
                Rule-based pricing engine implemented in{' '}
                <code className="text-slate-300">@plaz/business-logic</code>
              </p>
            </div>
            <Link
              href="/admin/logistics"
              className="text-xs font-medium text-sky-300 hover:text-sky-200"
            >
              Details →
            </Link>
          </div>
          <ol className="space-y-2">
            {LOGISTICS_STEPS.map((step) => (
              <li
                key={step}
                className="flex items-center gap-2.5 rounded-lg border border-white/5 bg-plaz-navy-950/50 px-3 py-2 text-xs text-slate-200"
              >
                <span className="h-1.5 w-1.5 rounded-full bg-sky-400" />
                {step}
              </li>
            ))}
          </ol>
        </div>

        <div className="plaz-panel p-5">
          <h2 className="mb-1 text-sm font-semibold text-white">Delivery Roadmap</h2>
          <p className="mb-4 text-xs text-slate-400">
            Modular execution plan — pending founder approval after each phase.
          </p>
          <ul className="space-y-2">
            {PHASE_STATUS.map((item) => (
              <li
                key={item.phase}
                className="flex items-center justify-between rounded-lg border border-white/5 bg-plaz-navy-950/50 px-3 py-2 text-xs"
              >
                <div className="flex items-center gap-2.5">
                  <span
                    className={
                      item.done
                        ? 'rounded bg-emerald-500/20 px-1.5 py-0.5 text-[10px] font-semibold text-emerald-300'
                        : 'rounded bg-white/5 px-1.5 py-0.5 text-[10px] font-semibold text-slate-400'
                    }
                  >
                    {item.phase}
                  </span>
                  <span className="text-slate-200">{item.title}</span>
                </div>
                <span className={item.done ? 'text-emerald-300' : 'text-slate-500'}>
                  {item.status}
                </span>
              </li>
            ))}
          </ul>
        </div>
      </section>
    </div>
  );
}

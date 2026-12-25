'use client';

import { useEffect, useState } from 'react';
import { ClipboardCheck, Package, Store, Truck } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface AdminKpiState {
  verifiedSellers: number | null;
  pendingVerifications: number | null;
  approvedProducts: number | null;
  activeShipments: number | null;
}

export function AdminDashboardKPIs() {
  const connected = isSupabaseConfigured();
  const [loading, setLoading] = useState(connected);
  const [error, setError] = useState<string | null>(null);
  const [kpis, setKpis] = useState<AdminKpiState | null>(null);

  useEffect(() => {
    if (!connected) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setLoading(false);
      return;
    }

    let active = true;
    void (async () => {
      try {
        const [activeSellersRes, pendingSellersRes, approvedProductsRes, activeShipmentsRes] =
          await Promise.all([
            supabase
              .from('sellers')
              .select('id', { count: 'exact', head: true })
              .eq('status', 'active'),
            supabase
              .from('sellers')
              .select('id', { count: 'exact', head: true })
              .eq('status', 'pending'),
            supabase
              .from('products')
              .select('id', { count: 'exact', head: true })
              .eq('approval_status', 'approved')
              .eq('lifecycle_status', 'published')
              .eq('is_active', true),
            supabase
              .from('logistics_shipments')
              .select('id', { count: 'exact', head: true })
              .not('status', 'in', '(delivered,returned)'),
          ]);

        if (!active) return;
        const errors: string[] = [];
        if (activeSellersRes.error) errors.push(`Verified Sellers: ${activeSellersRes.error.message}`);
        if (pendingSellersRes.error) errors.push(`Pending Verifications: ${pendingSellersRes.error.message}`);
        if (approvedProductsRes.error) errors.push(`Approved Products: ${approvedProductsRes.error.message}`);
        if (activeShipmentsRes.error) errors.push(`Active Shipments: ${activeShipmentsRes.error.message}`);
        if (errors.length > 0) setError(errors.join(' | '));

        setKpis({
          verifiedSellers: activeSellersRes.error ? null : (activeSellersRes.count ?? 0),
          pendingVerifications: pendingSellersRes.error ? null : (pendingSellersRes.count ?? 0),
          approvedProducts: approvedProductsRes.error ? null : (approvedProductsRes.count ?? 0),
          activeShipments: activeShipmentsRes.error ? null : (activeShipmentsRes.count ?? 0),
        });
      } catch (err) {
        if (active) setError((err as Error).message);
      } finally {
        if (active) setLoading(false);
      }
    })();

    return () => {
      active = false;
    };
  }, [connected]);

  const formatValue = (val: number | null | undefined) => {
    if (!connected) return '—';
    if (loading) return '…';
    if (val === null || val === undefined) return 'Error';
    return String(val);
  };

  const kpiCards = [
    {
      label: 'Verified Sellers',
      value: formatValue(kpis?.verifiedSellers),
      sub: connected ? 'Active sellers in public.sellers' : 'Awaiting Supabase connection',
      icon: Store,
    },
    {
      label: 'Pending Verifications',
      value: formatValue(kpis?.pendingVerifications),
      sub: connected ? 'Pending sellers awaiting review' : 'Awaiting Supabase connection',
      icon: ClipboardCheck,
    },
    {
      label: 'Approved Products',
      value: formatValue(kpis?.approvedProducts),
      sub: connected ? 'Approved, published & active' : 'Awaiting Supabase connection',
      icon: Package,
    },
    {
      label: 'Active Shipments',
      value: formatValue(kpis?.activeShipments),
      sub: connected ? 'Hub-and-spoke network' : 'Awaiting Supabase connection',
      icon: Truck,
    },
  ];

  return (
    <section className="space-y-2">
      {error && (
        <div className="rounded-lg border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">
          Unable to load live admin metrics: {error}
        </div>
      )}
      <div className="grid gap-4 sm:grid-cols-2 xl:grid-cols-4">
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
      </div>
    </section>
  );
}

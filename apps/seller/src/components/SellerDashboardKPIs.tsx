'use client';

import { useEffect, useState } from 'react';
import { BadgeCheck, Boxes, IndianRupee, ShoppingBag } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface SellerKpiState {
  activeProducts: number;
  pendingOrders: number;
  verificationStatus: string;
  pendingSettlementInr: number;
}

export function SellerDashboardKPIs() {
  const connected = isSupabaseConfigured();
  const [loading, setLoading] = useState(connected);
  const [error, setError] = useState<string | null>(null);
  const [kpis, setKpis] = useState<SellerKpiState | null>(null);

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
        const {
          data: { user },
        } = await supabase.auth.getUser();
        if (!user || !active) {
          setLoading(false);
          return;
        }

        const { data: seller, error: sellerErr } = await supabase
          .from('sellers')
          .select('id, status')
          .eq('user_id', user.id)
          .maybeSingle();

        if (sellerErr) throw sellerErr;
        if (!seller || !active) {
          setKpis({
            activeProducts: 0,
            pendingOrders: 0,
            verificationStatus: 'Not created',
            pendingSettlementInr: 0,
          });
          setLoading(false);
          return;
        }

        const [productsRes, ordersRes, settlementsRes] = await Promise.all([
          supabase
            .from('products')
            .select('id', { count: 'exact', head: true })
            .eq('seller_id', seller.id)
            .eq('is_active', true)
            .eq('approval_status', 'approved')
            .eq('lifecycle_status', 'published'),
          supabase
            .from('seller_order_summary')
            .select('order_id')
            .in('fulfilment_status', ['pending', 'awaiting_customer']),
          supabase
            .from('seller_settlements')
            .select('net_payout_inr, status')
            .eq('seller_id', seller.id)
            .in('status', ['draft', 'pending_approval', 'on_hold', 'approved']),
        ]);

        if (!active) return;

        const pendingSettlement = (settlementsRes.data ?? []).reduce(
          (sum, row) => sum + Number((row as { net_payout_inr?: number }).net_payout_inr ?? 0),
          0,
        );

        const rawStatus = String((seller as { status?: string }).status ?? 'pending');
        const label = rawStatus.charAt(0).toUpperCase() + rawStatus.slice(1).replace(/_/g, ' ');

        const distinctPendingOrders = new Set(
          ((ordersRes.data ?? []) as Array<{ order_id?: string | null }>)
            .map((r) => r.order_id)
            .filter((id): id is string => Boolean(id)),
        ).size;

        setKpis({
          activeProducts: productsRes.count ?? 0,
          pendingOrders: distinctPendingOrders,
          verificationStatus: label,
          pendingSettlementInr: pendingSettlement,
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

  const cards = [
    {
      label: 'Active Products',
      value: !connected ? '—' : loading ? '…' : String(kpis?.activeProducts ?? 0),
      icon: Boxes,
    },
    {
      label: 'Pending Orders',
      value: !connected ? '—' : loading ? '…' : String(kpis?.pendingOrders ?? 0),
      icon: ShoppingBag,
    },
    {
      label: 'Verification Status',
      value: !connected ? '—' : loading ? '…' : kpis?.verificationStatus ?? 'Pending',
      icon: BadgeCheck,
    },
    {
      label: 'Pending Settlement',
      value: !connected
        ? '—'
        : loading
          ? '…'
          : `₹${(kpis?.pendingSettlementInr ?? 0).toFixed(2)}`,
      icon: IndianRupee,
    },
  ];

  return (
    <div className="space-y-2">
      {error && (
        <div className="rounded-lg border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">
          Unable to load live seller metrics: {error}
        </div>
      )}
      <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
        {cards.map((c) => {
          const Icon = c.icon;
          return (
            <div key={c.label} className="plaz-panel p-5">
              <div className="flex items-center justify-between text-xs text-slate-400">
                <span>{c.label}</span>
                <Icon className="h-4 w-4 text-emerald-300" />
              </div>
              <div className="mt-3 text-2xl font-semibold text-white">{c.value}</div>
              <p className="mt-1 text-[11px] text-slate-500">
                {connected ? 'Live from Supabase' : 'Connect Supabase Cloud for live data'}
              </p>
            </div>
          );
        })}
      </div>
    </div>
  );
}

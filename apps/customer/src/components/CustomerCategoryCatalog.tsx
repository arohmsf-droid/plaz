'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchPublicProductsByCategorySlug,
  isSupabaseConfigured,
  type PublicProductRow,
} from '@plaz/api';

export function CustomerCategoryCatalog({ slug }: { slug: string }) {
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [products, setProducts] = useState<PublicProductRow[]>([]);

  useEffect(() => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setLoading(false);
      return;
    }
    let active = true;
    void fetchPublicProductsByCategorySlug(supabase, slug).then((res) => {
      if (!active) return;
      if (res.error) setError(res.error);
      else setProducts(res.data ?? []);
      setLoading(false);
    });
    return () => {
      active = false;
    };
  }, [slug]);

  if (loading) {
    return <div className="plaz-panel p-5 text-xs text-slate-400">Loading approved products...</div>;
  }
  if (error) {
    return <div className="rounded border border-rose-400/30 bg-rose-500/10 p-4 text-xs text-rose-100">{error}</div>;
  }
  if (products.length === 0) {
    return (
      <div className="plaz-panel flex items-start gap-3 p-5 text-xs text-slate-300">
        <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-sky-400" />
        <span>No approved, active products are listed in this category yet.</span>
      </div>
    );
  }

  return (
    <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
      {products.map((p) => (
        <Link
          key={p.id}
          href={`/products/${p.id}`}
          className="plaz-panel flex flex-col justify-between p-5 transition hover:border-sky-400/45"
        >
          <div>
            <div className="text-base font-semibold text-white">{p.name}</div>
            {p.short_description && (
              <p className="mt-1.5 text-xs text-slate-400">{p.short_description}</p>
            )}
            <div className="mt-3 text-sm font-semibold text-emerald-300">
              ₹{Number(p.base_price_inr).toFixed(2)}{' '}
              <span className="text-xs font-normal text-slate-400">/ {p.net_weight_kg} kg</span>
            </div>
          </div>
          <div className="mt-3 flex flex-wrap gap-1.5 text-[10px]">
            {p.requires_cold_chain && (
              <span className="rounded bg-sky-500/15 px-2 py-0.5 text-sky-200">Cold Chain</span>
            )}
            {p.has_verified_organic_evidence && (
              <span className="rounded bg-emerald-500/15 px-2 py-0.5 text-emerald-200">
                Verified Organic
              </span>
            )}
          </div>
        </Link>
      ))}
    </div>
  );
}

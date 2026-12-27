'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { MapPin, Store } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchPublicProductsBySellerId,
  fetchPublicSellerBySlug,
  isSupabaseConfigured,
  type PublicProductRow,
  type PublicSellerProfile,
} from '@plaz/api';

export function SellerStorefrontView({ slug }: { slug: string }) {
  const [seller, setSeller] = useState<PublicSellerProfile | null>(null);
  const [products, setProducts] = useState<PublicProductRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    let active = true;
    async function load() {
      if (!isSupabaseConfigured()) {
        setLoading(false);
        return;
      }
      const supabase = createBrowserSupabaseClient();
      if (!supabase) {
        setLoading(false);
        return;
      }
      setLoading(true);
      setError(null);
      const sRes = await fetchPublicSellerBySlug(supabase, slug);
      if (!active) return;
      if (sRes.error) {
        setError(sRes.error);
        setLoading(false);
        return;
      }
      if (!sRes.data) {
        setSeller(null);
        setProducts([]);
        setLoading(false);
        return;
      }
      setSeller(sRes.data);
      const pRes = await fetchPublicProductsBySellerId(supabase, sRes.data.id);
      if (!active) return;
      if (pRes.error) setError(pRes.error);
      else setProducts(pRes.data ?? []);
      setLoading(false);
    }
    void load();
    return () => {
      active = false;
    };
  }, [slug]);

  if (loading) {
    return <div className="plaz-panel p-6 text-xs text-slate-400">Loading seller storefront...</div>;
  }

  if (error) {
    return (
      <div className="rounded-lg border border-rose-400/30 bg-rose-500/10 p-4 text-xs text-rose-100">
        {error}
      </div>
    );
  }

  if (!seller) {
    return (
      <div className="plaz-panel space-y-2 p-6 text-xs text-slate-300">
        <div className="text-base font-semibold text-white">Seller Not Found</div>
        <p className="text-slate-400">
          This storefront does not exist or is not currently publicly available.
        </p>
        <Link href="/" className="inline-block text-sky-300 hover:underline">
          ← Browse approved products
        </Link>
      </div>
    );
  }

  return (
    <div className="space-y-6">
      <div className="plaz-panel space-y-3 p-6">
        <Link href="/" className="text-xs text-sky-300 hover:underline">
          ← Back to Discover
        </Link>
        <div className="flex flex-wrap items-center justify-between gap-3">
          <div>
            <h1 className="flex items-center gap-2 text-2xl font-semibold text-white">
              <Store className="h-5 w-5 text-sky-400" />
              {seller.business_name}
            </h1>
            {(seller.city || seller.state) && (
              <p className="mt-1 flex items-center gap-1 text-xs text-slate-400">
                <MapPin className="h-3.5 w-3.5" />
                {[seller.city, seller.state].filter(Boolean).join(', ')}
              </p>
            )}
          </div>
          <div className="flex flex-wrap gap-1.5 text-[10px]">
            <span className="rounded border border-emerald-400/30 bg-emerald-500/15 px-2 py-0.5 text-emerald-200">
              {seller.status}
            </span>
            {seller.is_custom_pack_friendly && (
              <span className="rounded border border-sky-400/30 bg-sky-500/15 px-2 py-0.5 text-sky-200">
                Custom Pack Friendly
              </span>
            )}
          </div>
        </div>
        {seller.description && <p className="text-xs leading-relaxed text-slate-300">{seller.description}</p>}
      </div>

      <section className="space-y-3">
        <h2 className="text-base font-semibold text-white">
          Approved Products ({products.length})
        </h2>
        {products.length === 0 ? (
          <div className="plaz-panel p-5 text-xs text-slate-400">
            No approved products are currently listed by this seller.
          </div>
        ) : (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-3">
            {products.map((p) => (
              <Link
                key={p.id}
                href={`/products/${p.id}`}
                className="plaz-panel flex flex-col justify-between p-4 transition hover:border-sky-400/45"
              >
                <div>
                  <div className="text-sm font-semibold text-white">{p.name}</div>
                  {p.short_description && (
                    <p className="mt-1 line-clamp-2 text-xs text-slate-400">{p.short_description}</p>
                  )}
                </div>
                <div className="mt-3 flex items-end justify-between">
                  <div className="text-sm font-bold text-emerald-300">
                    ₹{Number(p.base_price_inr).toFixed(2)}
                  </div>
                  <div className="text-[10px] text-slate-400">{p.unit_label}</div>
                </div>
              </Link>
            ))}
          </div>
        )}
      </section>
    </div>
  );
}

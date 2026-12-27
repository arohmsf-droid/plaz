'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { RefreshCw, Search, Snowflake, X } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchPublicCategories,
  isSupabaseConfigured,
  searchPublicProducts,
  type PublicProductRow,
} from '@plaz/api';

interface CategoryItem {
  id: string;
  name: string;
  slug: string;
  requires_cold_chain: boolean;
  requires_fssai: boolean;
}

export function CustomerProductCatalogExplorer() {
  const [categories, setCategories] = useState<CategoryItem[]>([]);
  const [products, setProducts] = useState<PublicProductRow[]>([]);
  const [query, setQuery] = useState('');
  const [categorySlug, setCategorySlug] = useState('');
  const [minPrice, setMinPrice] = useState('');
  const [maxPrice, setMaxPrice] = useState('');
  const [coldChainOnly, setColdChainOnly] = useState(false);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);

  const loadCategories = useCallback(async () => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await fetchPublicCategories(supabase);
    if (!res.error && res.data) setCategories(res.data);
  }, []);

  const loadProducts = useCallback(async () => {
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
    const minNum = minPrice.trim() ? Number(minPrice) : null;
    const maxNum = maxPrice.trim() ? Number(maxPrice) : null;
    if (minNum !== null && maxNum !== null && minNum > maxNum) {
      setError('Minimum price cannot exceed maximum price.');
      setLoading(false);
      return;
    }
    const res = await searchPublicProducts(supabase, {
      query: query.trim() || undefined,
      categorySlug: categorySlug || undefined,
      minPrice: minNum,
      maxPrice: maxNum,
      coldChainOnly,
      availableOnly: true,
    });
    if (res.error) {
      setError(res.error);
      setProducts([]);
    } else {
      setProducts(res.data ?? []);
    }
    setLoading(false);
  }, [query, categorySlug, minPrice, maxPrice, coldChainOnly]);

  useEffect(() => {
    void loadCategories();
  }, [loadCategories]);

  useEffect(() => {
    const t = setTimeout(() => {
      void loadProducts();
    }, 200);
    return () => clearTimeout(t);
  }, [loadProducts]);

  function resetFilters() {
    setQuery('');
    setCategorySlug('');
    setMinPrice('');
    setMaxPrice('');
    setColdChainOnly(false);
  }

  const hasActiveFilters = Boolean(query || categorySlug || minPrice || maxPrice || coldChainOnly);

  return (
    <div className="space-y-8">
      <section>
        <div className="mb-4 flex items-center justify-between gap-2">
          <h2 className="text-lg font-semibold text-white">Shop Core Categories</h2>
          {categories.length > 0 && (
            <span className="text-xs text-slate-400">{categories.length} active categories</span>
          )}
        </div>
        {categories.length === 0 && !loading ? (
          <div className="plaz-panel p-5 text-xs text-slate-400">
            Active categories will appear here once published in the catalog.
          </div>
        ) : (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {categories.map((cat) => (
              <Link
                key={cat.slug}
                href={`/categories/${cat.slug}`}
                className="plaz-panel group flex flex-col justify-between p-5 transition hover:border-sky-400/45"
              >
                <div>
                  <div className="text-base font-semibold text-white group-hover:text-sky-200">
                    {cat.name}
                  </div>
                  <p className="mt-2 text-xs text-slate-400">
                    {cat.requires_cold_chain
                      ? 'Handled through cold-chain collection hubs.'
                      : 'Verified local seller sourcing & intake checks.'}
                  </p>
                </div>
                <span className="mt-4 inline-flex w-fit rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
                  {cat.requires_fssai ? 'FSSAI Verified Sellers' : 'Quality Checked'}
                </span>
              </Link>
            ))}
          </div>
        )}
      </section>

      <section className="space-y-4">
        <div className="plaz-panel space-y-3 p-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <h2 className="text-base font-semibold text-white">Search &amp; Filter Approved Products</h2>
            {hasActiveFilters && (
              <button
                type="button"
                onClick={resetFilters}
                className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-xs text-slate-200 hover:bg-white/10"
              >
                <X className="h-3.5 w-3.5" /> Clear Filters
              </button>
            )}
          </div>
          <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-5">
            <div className="relative lg:col-span-2">
              <Search className="pointer-events-none absolute left-3 top-1/2 h-4 w-4 -translate-y-1/2 text-slate-400" />
              <input
                type="search"
                aria-label="Search products"
                placeholder="Search products..."
                value={query}
                onChange={(e) => setQuery(e.target.value)}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2 pl-9 pr-3 text-xs text-white placeholder:text-slate-500"
              />
            </div>
            <select
              aria-label="Filter by category"
              value={categorySlug}
              onChange={(e) => setCategorySlug(e.target.value)}
              className="rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
            >
              <option value="">All Categories</option>
              {categories.map((c) => (
                <option key={c.slug} value={c.slug}>
                  {c.name}
                </option>
              ))}
            </select>
            <div className="flex gap-2">
              <input
                type="number"
                min="0"
                aria-label="Minimum price INR"
                placeholder="Min ₹"
                value={minPrice}
                onChange={(e) => setMinPrice(e.target.value)}
                className="w-1/2 rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white placeholder:text-slate-500"
              />
              <input
                type="number"
                min="0"
                aria-label="Maximum price INR"
                placeholder="Max ₹"
                value={maxPrice}
                onChange={(e) => setMaxPrice(e.target.value)}
                className="w-1/2 rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-2 text-xs text-white placeholder:text-slate-500"
              />
            </div>
            <label className="flex cursor-pointer items-center gap-2 rounded-lg border border-white/15 bg-plaz-navy-950/40 px-3 py-2 text-xs text-slate-200">
              <input
                type="checkbox"
                checked={coldChainOnly}
                onChange={(e) => setColdChainOnly(e.target.checked)}
              />
              <Snowflake className="h-3.5 w-3.5 text-sky-400" />
              Cold-chain only
            </label>
          </div>
        </div>

        {error && (
          <div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-rose-400/30 bg-rose-500/10 p-3 text-xs text-rose-100">
            <span>{error}</span>
            <button
              type="button"
              onClick={() => void loadProducts()}
              className="inline-flex items-center gap-1 rounded border border-rose-300/40 px-2.5 py-1 text-[11px] hover:bg-rose-500/20"
            >
              <RefreshCw className="h-3 w-3" /> Retry
            </button>
          </div>
        )}

        {loading ? (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
            {[1, 2, 3, 4].map((n) => (
              <div key={n} className="plaz-panel h-32 animate-pulse p-5" />
            ))}
          </div>
        ) : products.length === 0 ? (
          <div className="plaz-panel space-y-2 p-6 text-center text-xs text-slate-400">
            <div>No approved, available products match your current filters.</div>
            {hasActiveFilters && (
              <button
                type="button"
                onClick={resetFilters}
                className="rounded border border-white/15 bg-white/5 px-3 py-1.5 text-slate-200 hover:bg-white/10"
              >
                Reset Filters
              </button>
            )}
          </div>
        ) : (
          <div className="grid gap-4 sm:grid-cols-2 lg:grid-cols-4">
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
                <div className="mt-4 flex items-end justify-between gap-2">
                  <div>
                    <div className="text-sm font-bold text-emerald-300">
                      ₹{Number(p.base_price_inr).toFixed(2)}
                    </div>
                    <div className="text-[10px] text-slate-400">
                      {p.unit_label}
                      {p.mrp_inr != null && Number(p.mrp_inr) > Number(p.base_price_inr) && (
                        <span className="ml-1.5 line-through">₹{Number(p.mrp_inr).toFixed(2)}</span>
                      )}
                    </div>
                  </div>
                  {p.requires_cold_chain && (
                    <span className="rounded bg-sky-500/15 px-1.5 py-0.5 text-[10px] text-sky-200">
                      Cold-chain
                    </span>
                  )}
                </div>
              </Link>
            ))}
          </div>
        )}
      </section>
    </div>
  );
}

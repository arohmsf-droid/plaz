'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { ShoppingCart } from 'lucide-react';
import {
  addToCustomerCart,
  createBrowserSupabaseClient,
  fetchPublicProductBadges,
  fetchPublicProductById,
  isSupabaseConfigured,
  type PublicProductBadge,
  type PublicProductRow,
} from '@plaz/api';

export function CustomerProductDetail({ productId }: { productId: string }) {
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [product, setProduct] = useState<PublicProductRow | null>(null);
  const [badges, setBadges] = useState<PublicProductBadge[]>([]);
  const [quantity, setQuantity] = useState(1);
  const [adding, setAdding] = useState(false);
  const [cartMsg, setCartMsg] = useState<string | null>(null);
  const [cartErr, setCartErr] = useState<string | null>(null);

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
    void Promise.all([
      fetchPublicProductById(supabase, productId),
      fetchPublicProductBadges(supabase, productId),
    ]).then(([pRes, bRes]) => {
      if (!active) return;
      if (pRes.error) setError(pRes.error);
      else setProduct(pRes.data);
      if (bRes.data) setBadges(bRes.data);
      setLoading(false);
    });
    return () => {
      active = false;
    };
  }, [productId]);

  if (loading) return <div className="text-xs text-slate-400">Loading product details...</div>;
  if (error) return <div className="rounded border border-rose-400/30 bg-rose-500/10 p-3 text-xs text-rose-100">{error}</div>;
  if (!product) {
    return (
      <div className="rounded border border-amber-400/30 bg-amber-500/10 p-3 text-xs text-amber-100">
        This product is not currently approved or active for customer viewing.
      </div>
    );
  }

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <h1 className="text-2xl font-semibold text-white">{product.name}</h1>
        <div className="text-xl font-bold text-emerald-300">
          ₹{Number(product.base_price_inr).toFixed(2)}{' '}
          <span className="text-xs font-normal text-slate-400">/ {product.net_weight_kg} kg ({product.unit_label})</span>
        </div>
      </div>
      {product.description && <p className="text-sm text-slate-300">{product.description}</p>}
      <div className="flex flex-wrap gap-2 text-[11px]">
        {product.requires_cold_chain && (
          <span className="rounded-full border border-sky-400/30 bg-sky-500/15 px-2.5 py-0.5 text-sky-200">
            Cold-chain required
          </span>
        )}
        {product.has_verified_organic_evidence && (
          <span className="rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2.5 py-0.5 text-emerald-200">
            Verified Organic Evidence
          </span>
        )}
        {badges.map((b) => (
          <span
            key={b.id}
            className="rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2.5 py-0.5 text-emerald-100"
          >
            {b.badge_name}
          </span>
        ))}
      </div>
      <div className="flex flex-wrap items-center gap-3 border-t border-white/10 pt-3">
        <label className="flex items-center gap-2 text-xs text-slate-300">
          <span>Qty</span>
          <input
            type="number"
            min={1}
            max={999}
            value={quantity}
            onChange={(e) => setQuantity(Math.max(1, Math.min(999, Math.floor(Number(e.target.value) || 1))))}
            className="w-20 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1.5 text-sm text-white"
          />
        </label>
        <button
          type="button"
          disabled={adding || !product.is_active || product.approval_status !== 'approved'}
          onClick={async () => {
            const supabase = createBrowserSupabaseClient();
            if (!supabase) return;
            setAdding(true);
            setCartErr(null);
            setCartMsg(null);
            const res = await addToCustomerCart(supabase, product.id, quantity);
            setAdding(false);
            if (res.error || !res.data) {
              setCartErr(res.error ?? 'Could not add item to cart.');
            } else {
              setCartMsg(`Added to cart (quantity in cart: ${res.data.quantity}).`);
            }
          }}
          className="inline-flex items-center gap-2 rounded-lg bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
        >
          <ShoppingCart className="h-4 w-4" />
          {adding ? 'Adding...' : 'Add to Cart'}
        </button>
        <Link href="/cart" className="text-xs text-sky-300 hover:underline">
          View Cart →
        </Link>
      </div>
      {cartMsg && (
        <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-xs text-emerald-100">
          {cartMsg}
        </div>
      )}
      {cartErr && (
        <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">
          {cartErr}
        </div>
      )}
    </div>
  );
}

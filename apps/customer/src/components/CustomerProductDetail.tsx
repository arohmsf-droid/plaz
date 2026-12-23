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
import {
  evaluateProductAvailability,
  isStockUnavailableError,
} from '@/lib/product-availability';

export function CustomerProductDetail({ productId }: { productId: string }) {
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [product, setProduct] = useState<PublicProductRow | null>(null);
  const [sellerActive, setSellerActive] = useState<boolean | null>(null);
  const [serverStockExhausted, setServerStockExhausted] = useState(false);
  const [badges, setBadges] = useState<PublicProductBadge[]>([]);
  const [quantity, setQuantity] = useState(1);
  const [adding, setAdding] = useState(false);
  const [cartMsg, setCartMsg] = useState<string | null>(null);
  const [cartErr, setCartErr] = useState<string | null>(null);

  async function loadProductAndSeller() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return { prod: null as PublicProductRow | null, isSellerActive: null as boolean | null };
    const pRes = await fetchPublicProductById(supabase, productId);
    if (pRes.error) {
      return { prod: null, isSellerActive: null, error: pRes.error };
    }
    const prod = pRes.data;
    let isSellerActive: boolean | null = null;
    if (prod?.seller_id) {
      const { data: sellerRow } = await supabase
        .from('sellers')
        .select('id, status')
        .eq('id', prod.seller_id)
        .maybeSingle();
      // Under sellers_anon_public_safe RLS, only active sellers are returned.
      isSellerActive = Boolean(sellerRow && sellerRow.status === 'active');
    }
    return { prod, isSellerActive };
  }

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
      loadProductAndSeller(),
      fetchPublicProductBadges(supabase, productId),
    ]).then(([pState, bRes]) => {
      if (!active) return;
      if ('error' in pState && pState.error) setError(pState.error);
      else {
        setProduct(pState.prod);
        setSellerActive(pState.isSellerActive);
      }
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

  const availability = evaluateProductAvailability({
    isActive: product.is_active,
    approvalStatus: product.approval_status,
    lifecycleStatus: (product as { lifecycle_status?: string | null }).lifecycle_status ?? null,
    sellerActive,
    availableQuantity: serverStockExhausted ? 0 : undefined,
  });

  const maxQty = availability.maxQuantity > 0 ? availability.maxQuantity : 1;

  return (
    <div className="space-y-3">
      <div className="flex flex-wrap items-baseline justify-between gap-2">
        <div className="flex flex-wrap items-center gap-2.5">
          <h1 className="text-2xl font-semibold text-white">{product.name}</h1>
          {availability.badgeLabel && (
            <span
              className={
                availability.canAddToCart
                  ? 'rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2.5 py-0.5 text-[11px] font-medium text-emerald-200'
                  : 'rounded-full border border-rose-400/35 bg-rose-500/15 px-2.5 py-0.5 text-[11px] font-medium text-rose-200'
              }
            >
              {availability.badgeLabel}
            </span>
          )}
        </div>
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
      {availability.reason && (
        <div className="rounded border border-amber-400/30 bg-amber-500/10 p-2.5 text-xs text-amber-100">
          {availability.reason}
        </div>
      )}
      <div className="flex flex-wrap items-center gap-3 border-t border-white/10 pt-3">
        <label className="flex items-center gap-2 text-xs text-slate-300">
          <span>Qty</span>
          <input
            type="number"
            min={1}
            max={maxQty}
            disabled={!availability.canAddToCart}
            value={Math.min(quantity, maxQty)}
            onChange={(e) => setQuantity(Math.max(1, Math.min(maxQty, Math.floor(Number(e.target.value) || 1))))}
            className="w-20 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1.5 text-sm text-white disabled:opacity-50"
          />
        </label>
        <button
          type="button"
          disabled={adding || !availability.canAddToCart}
          onClick={async () => {
            const supabase = createBrowserSupabaseClient();
            if (!supabase) return;
            setAdding(true);
            setCartErr(null);
            setCartMsg(null);
            // Refresh live product & seller availability before mutating cart
            const refreshed = await loadProductAndSeller();
            if ('error' in refreshed && refreshed.error) {
              setAdding(false);
              setCartErr(refreshed.error);
              return;
            }
            if (!refreshed.prod) {
              setProduct(null);
              setAdding(false);
              setCartErr('This product is no longer available.');
              return;
            }
            setProduct(refreshed.prod);
            setSellerActive(refreshed.isSellerActive);
            const preCheck = evaluateProductAvailability({
              isActive: refreshed.prod.is_active,
              approvalStatus: refreshed.prod.approval_status,
              lifecycleStatus: (refreshed.prod as { lifecycle_status?: string | null }).lifecycle_status ?? null,
              sellerActive: refreshed.isSellerActive,
            });
            if (!preCheck.canAddToCart) {
              setAdding(false);
              setCartErr(preCheck.reason ?? 'Item is currently unavailable.');
              return;
            }

            const res = await addToCustomerCart(supabase, refreshed.prod.id, Math.min(quantity, maxQty));
            setAdding(false);
            if (res.error || !res.data) {
              const msg = res.error ?? 'Could not add item to cart.';
              if (isStockUnavailableError(msg)) {
                setServerStockExhausted(true);
              }
              setCartErr(msg);
            } else {
              setServerStockExhausted(false);
              setCartMsg(`Added to cart (quantity in cart: ${res.data.quantity}).`);
            }
          }}
          className="inline-flex items-center gap-2 rounded-lg bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:opacity-50"
        >
          <ShoppingCart className="h-4 w-4" />
          {adding ? 'Adding...' : availability.isOutOfStock ? 'Out of Stock' : 'Add to Cart'}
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

'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { Minus, Plus, RefreshCw, ShoppingBag, Trash2 } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchCustomerCart,
  isSupabaseConfigured,
  removeCartItem,
  updateCartItemQuantity,
  type CustomerCartItemRow,
} from '@plaz/api';

export function CustomerCartManager() {
  const [configured, setConfigured] = useState(true);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [items, setItems] = useState<CustomerCartItemRow[]>([]);
  const [error, setError] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setConfigured(false);
      setLoading(false);
      return;
    }
    setConfigured(true);
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const res = await fetchCustomerCart(supabase);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to load cart.');
      setItems([]);
    } else {
      setItems(res.data.items);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function handleQty(item: CustomerCartItemRow, nextQty: number) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(item.id);
    setError(null);
    if (nextQty <= 0) {
      const res = await removeCartItem(supabase, item.id);
      if (res.error) setError(res.error);
    } else {
      const res = await updateCartItemQuantity(supabase, item.id, nextQty);
      if (res.error) setError(res.error);
    }
    setBusyId(null);
    await load();
  }

  async function handleRemove(itemId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(itemId);
    setError(null);
    const res = await removeCartItem(supabase, itemId);
    if (res.error) setError(res.error);
    setBusyId(null);
    await load();
  }

  const hasBlocker = items.some((i) => {
    if (i.batch_id) return true;
    if (!i.product) return true;
    return (
      !i.product.is_active ||
      i.product.approval_status !== 'approved' ||
      i.product.lifecycle_status !== 'published'
    );
  });

  const estimatedSubtotal = items.reduce((acc, item) => {
    const price = Number(item.product?.base_price_inr ?? 0);
    return acc + price * item.quantity;
  }, 0);

  if (!configured) {
    return <div className="plaz-panel p-6 text-xs text-slate-300">Supabase Cloud is not configured yet.</div>;
  }

  return (
    <div className="plaz-panel space-y-4 p-6">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <ShoppingBag className="h-5 w-5 text-emerald-400" />
          <h1 className="text-xl font-semibold text-white">Shopping Cart</h1>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-xs text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      {error && (
        <div className="rounded border border-rose-400/30 bg-rose-500/10 p-3 text-xs text-rose-100">
          {error}{' '}
          {error.toLowerCase().includes('sign in') && (
            <Link href="/login?next=/cart" className="ml-1 text-sky-300 underline">
              Sign in →
            </Link>
          )}
        </div>
      )}

      {loading ? (
        <div className="text-xs text-slate-400">Loading cart...</div>
      ) : items.length === 0 ? (
        <div className="space-y-3 text-xs text-slate-400">
          <p>Your cart is empty.</p>
          <Link
            href="/categories/fruits-and-vegetables"
            className="inline-flex rounded-lg border border-white/15 bg-white/5 px-3 py-1.5 text-sky-200 hover:bg-white/10"
          >
            Browse Approved Products →
          </Link>
        </div>
      ) : (
        <>
          <div className="space-y-3">
            {items.map((item) => {
              const p = item.product;
              const eligible =
                !item.batch_id &&
                p !== null &&
                p.is_active &&
                p.approval_status === 'approved' &&
                p.lifecycle_status === 'published';
              return (
                <div
                  key={item.id}
                  className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs"
                >
                  <div className="space-y-1">
                    <div className="font-semibold text-white">
                      {p ? (
                        <Link href={`/products/${p.id}`} className="hover:underline">
                          {p.name}
                        </Link>
                      ) : (
                        'Unavailable product'
                      )}
                    </div>
                    {p && (
                      <div className="text-[11px] text-slate-400">
                        {p.sku} · ₹{Number(p.base_price_inr).toFixed(2)} / {p.unit_label} (excl. {p.tax_rate_percent}% GST)
                      </div>
                    )}
                    {item.batch_id && (
                      <div className="text-[11px] text-amber-300">
                        Batch/pre-order items are not supported in standard checkout. Remove to proceed.
                      </div>
                    )}
                    {!eligible && !item.batch_id && (
                      <div className="text-[11px] text-rose-300">
                        This product is currently unavailable or awaiting approval. Remove to proceed.
                      </div>
                    )}
                  </div>
                  <div className="flex items-center gap-3">
                    <div className="inline-flex items-center gap-1 rounded border border-white/15 bg-plaz-navy-950/80 p-1">
                      <button
                        type="button"
                        disabled={busyId === item.id}
                        onClick={() => void handleQty(item, item.quantity - 1)}
                        className="rounded p-1 text-slate-300 hover:bg-white/10 disabled:opacity-40"
                        aria-label="Decrease quantity"
                      >
                        <Minus className="h-3.5 w-3.5" />
                      </button>
                      <span className="min-w-[24px] text-center font-medium text-white">{item.quantity}</span>
                      <button
                        type="button"
                        disabled={busyId === item.id}
                        onClick={() => void handleQty(item, item.quantity + 1)}
                        className="rounded p-1 text-slate-300 hover:bg-white/10 disabled:opacity-40"
                        aria-label="Increase quantity"
                      >
                        <Plus className="h-3.5 w-3.5" />
                      </button>
                    </div>
                    <div className="min-w-[76px] text-right font-semibold text-white">
                      ₹{(Number(p?.base_price_inr ?? 0) * item.quantity).toFixed(2)}
                    </div>
                    <button
                      type="button"
                      disabled={busyId === item.id}
                      onClick={() => void handleRemove(item.id)}
                      className="rounded border border-rose-400/20 p-1.5 text-rose-300 hover:bg-rose-500/15 disabled:opacity-40"
                      aria-label="Remove item"
                    >
                      <Trash2 className="h-3.5 w-3.5" />
                    </button>
                  </div>
                </div>
              );
            })}
          </div>

          <div className="flex flex-wrap items-center justify-between gap-3 border-t border-white/10 pt-4 text-xs">
            <div className="text-slate-300">
              Live Items Subtotal (excl. GST, fees &amp; delivery):{' '}
              <strong className="text-base text-white">₹{estimatedSubtotal.toFixed(2)}</strong>
            </div>
            <Link
              href={hasBlocker ? '#' : '/checkout'}
              aria-disabled={hasBlocker}
              onClick={(e) => {
                if (hasBlocker) e.preventDefault();
              }}
              className={`inline-flex rounded-lg px-4 py-2 font-semibold text-white ${
                hasBlocker
                  ? 'cursor-not-allowed bg-slate-600/50'
                  : 'bg-blue-600 hover:bg-blue-500'
              }`}
            >
              Proceed to Checkout →
            </Link>
          </div>
          <p className="text-[11px] text-slate-400">
            Final unit prices, GST, platform fees, delivery charges, and stock availability are validated atomically on the server at checkout.
          </p>
        </>
      )}
    </div>
  );
}

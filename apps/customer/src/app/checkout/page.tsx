'use client';

import { useCallback, useEffect, useState } from 'react';
import Link from 'next/link';
import { useRouter } from 'next/navigation';
import { Lock, MapPin, RefreshCw, ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  createOrderFromCart,
  fetchCustomerCart,
  formatServiceabilityError,
  generateCheckoutIdempotencyKey,
  isSupabaseConfigured,
  previewCartCheckout,
  type CheckoutPreviewResult,
  type CustomerCartItemRow,
} from '@plaz/api';

interface SavedAddress {
  id: string;
  label: string;
  recipient_name: string;
  address_line_1: string;
  city: string;
  state: string;
  postal_code: string;
  is_default: boolean;
}

export default function CheckoutPage() {
  const router = useRouter();
  const [loading, setLoading] = useState(true);
  const [previewLoading, setPreviewLoading] = useState(false);
  const [submitting, setSubmitting] = useState(false);
  const [items, setItems] = useState<CustomerCartItemRow[]>([]);
  const [savedAddresses, setSavedAddresses] = useState<SavedAddress[]>([]);
  const [selectedAddressId, setSelectedAddressId] = useState('');
  const [allowEquivalentReplacement, setAllowEquivalentReplacement] = useState(false);
  const [notes, setNotes] = useState('');
  const [preview, setPreview] = useState<CheckoutPreviewResult | null>(null);
  const [previewError, setPreviewError] = useState<string | null>(null);
  const [submitError, setSubmitError] = useState<string | null>(null);
  const [idempotencyKey, setIdempotencyKey] = useState(() => generateCheckoutIdempotencyKey());

  const loadInitial = useCallback(async () => {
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
    setSubmitError(null);
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) {
      setSubmitError('Please sign in to place an order.');
      setLoading(false);
      return;
    }
    const [{ data: cust }, cartRes] = await Promise.all([
      supabase.from('customers').select('id').eq('user_id', userData.user.id).maybeSingle(),
      fetchCustomerCart(supabase),
    ]);
    if (cartRes.error) setSubmitError(cartRes.error);
    else setItems(cartRes.data?.items ?? []);

    if (cust?.id) {
      const { data: addrs } = await supabase
        .from('customer_addresses')
        .select('id, label, recipient_name, address_line_1, city, state, postal_code, is_default')
        .eq('customer_id', cust.id)
        .order('is_default', { ascending: false })
        .order('created_at', { ascending: false });
      const list = (addrs ?? []) as SavedAddress[];
      setSavedAddresses(list);
      const preferred = list.find((a) => a.is_default) ?? list[0];
      if (preferred) setSelectedAddressId((prev) => prev || preferred.id);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void loadInitial();
  }, [loadInitial]);

  const loadPreview = useCallback(async (addressId: string) => {
    if (!addressId || !isSupabaseConfigured()) {
      setPreview(null);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setPreviewLoading(true);
    setPreviewError(null);
    const res = await previewCartCheckout(supabase, addressId);
    if (res.error || !res.data) {
      setPreview(null);
      setPreviewError(formatServiceabilityError(res.error ?? 'Could not calculate checkout summary.'));
    } else {
      setPreview(res.data);
    }
    setPreviewLoading(false);
  }, []);

  useEffect(() => {
    if (selectedAddressId && items.length > 0) {
      void loadPreview(selectedAddressId);
    } else {
      setPreview(null);
      setPreviewError(null);
    }
  }, [selectedAddressId, items.length, loadPreview]);

  async function handlePlaceOrder() {
    if (!selectedAddressId) {
      setSubmitError('Please select a delivery address.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSubmitting(true);
    setSubmitError(null);
    const res = await createOrderFromCart(supabase, {
      deliveryAddressId: selectedAddressId,
      idempotencyKey,
      orderType: 'standard',
      allowEquivalentReplacement,
      notes,
    });
    setSubmitting(false);
    if (res.error || !res.data) {
      setSubmitError(formatServiceabilityError(res.error ?? 'Order creation failed.'));
      return;
    }
    // Rotate idempotency key for future orders and redirect to live orders history
    setIdempotencyKey(generateCheckoutIdempotencyKey());
    router.push(`/orders?created=${encodeURIComponent(res.data.order_number)}`);
    router.refresh();
  }

  return (
    <div className="grid gap-6 lg:grid-cols-3">
      <div className="plaz-panel space-y-5 p-6 lg:col-span-2">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div>
            <h1 className="text-xl font-semibold text-white">Standard Checkout</h1>
            <p className="mt-1 text-xs text-slate-400">
              All prices, GST, platform fees, and delivery charges are calculated strictly by the server from live database records.
            </p>
          </div>
          <Link href="/cart" className="text-xs text-sky-300 hover:underline">
            ← Edit Cart
          </Link>
        </div>

        {loading ? (
          <div className="text-xs text-slate-400">Loading your cart and addresses...</div>
        ) : items.length === 0 ? (
          <div className="space-y-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs text-slate-300">
            <div>Your cart is empty. Add an approved standard product before checking out.</div>
            <Link href="/categories/fruits-and-vegetables" className="inline-block text-sky-300 underline">
              Browse Products →
            </Link>
          </div>
        ) : (
          <div className="space-y-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs">
            <div className="font-semibold text-white">Cart Items ({items.length})</div>
            {items.map((item) => (
              <div key={item.id} className="flex items-center justify-between border-t border-white/5 pt-2 text-slate-300">
                <span>
                  {item.product?.name ?? 'Unavailable product'} × {item.quantity}
                </span>
                <span>₹{(Number(item.product?.base_price_inr ?? 0) * item.quantity).toFixed(2)}</span>
              </div>
            ))}
          </div>
        )}

        <div className="space-y-2 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3.5 text-xs">
          <div className="flex items-center justify-between gap-2">
            <div className="flex items-center gap-1.5 font-medium text-white">
              <MapPin className="h-3.5 w-3.5 text-emerald-400" />
              <span>Delivery Address</span>
            </div>
            <Link href="/addresses" className="text-[11px] text-sky-300 hover:underline">
              Manage addresses →
            </Link>
          </div>
          {savedAddresses.length === 0 ? (
            <p className="text-slate-400">
              No saved addresses yet. Add one under <Link href="/addresses" className="text-sky-300 hover:underline">Addresses</Link>.
            </p>
          ) : (
            <select
              value={selectedAddressId}
              onChange={(e) => setSelectedAddressId(e.target.value)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-xs text-white"
            >
              {savedAddresses.map((addr) => (
                <option key={addr.id} value={addr.id}>
                  {addr.label}
                  {addr.is_default ? ' (Default)' : ''} — {addr.recipient_name}, {addr.address_line_1},{' '}
                  {addr.city}, {addr.state} {addr.postal_code}
                </option>
              ))}
            </select>
          )}
        </div>

        <label className="block text-xs text-slate-300">
          <span className="mb-1 block">Delivery Notes (optional)</span>
          <input
            type="text"
            value={notes}
            onChange={(e) => setNotes(e.target.value)}
            placeholder="Gate code or drop-off instruction"
            className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
          />
        </label>

        <label className="flex cursor-pointer items-start gap-3 rounded-lg border border-sky-400/30 bg-sky-500/10 p-3.5 text-xs text-slate-100">
          <input
            type="checkbox"
            checked={allowEquivalentReplacement}
            onChange={(e) => setAllowEquivalentReplacement(e.target.checked)}
            className="mt-0.5 h-4 w-4 shrink-0"
          />
          <span>
            <strong className="text-sky-200">
              Equivalent-seller automatic replacement consent
            </strong>
            <br />
            If the original seller cannot fulfil, allow PLAZ to replace only with an exact-spec
            product having the same or higher verification tag, price, quantity, and delivery date.
          </span>
        </label>

        <div className="flex items-start gap-2.5 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3 text-xs text-slate-300">
          <Lock className="mt-0.5 h-4 w-4 shrink-0 text-sky-400" />
          <span>
            Orders are created in <code className="text-sky-200">pending_payment</code> status. Live
            payments, stored-value wallets, and payouts remain disabled pending separate approval.
          </span>
        </div>
      </div>

      <div className="plaz-panel flex flex-col justify-between p-6">
        <div>
          <div className="flex items-center justify-between gap-2">
            <h2 className="text-sm font-semibold text-white">Server-Calculated Summary</h2>
            <button
              type="button"
              disabled={!selectedAddressId || previewLoading}
              onClick={() => void loadPreview(selectedAddressId)}
              className="rounded border border-white/15 p-1 text-slate-300 hover:bg-white/10 disabled:opacity-40"
              aria-label="Refresh summary"
            >
              <RefreshCw className="h-3.5 w-3.5" />
            </button>
          </div>

          {previewLoading ? (
            <div className="mt-4 text-xs text-slate-400">Calculating authoritative totals...</div>
          ) : previewError ? (
            <div className="mt-4 rounded border border-amber-400/30 bg-amber-500/10 p-3 text-xs text-amber-100">
              {previewError}
            </div>
          ) : !preview ? (
            <div className="mt-4 text-xs text-slate-400">
              Add items to your cart and select a saved delivery address to calculate totals.
            </div>
          ) : (
            <dl className="mt-4 space-y-2.5 text-xs">
              <div className="flex justify-between text-slate-300">
                <dt>Items Subtotal</dt>
                <dd>₹{Number(preview.items_subtotal_inr).toFixed(2)}</dd>
              </div>
              <div className="flex justify-between text-slate-400">
                <dt>Promo Discount</dt>
                <dd>₹{Number(preview.discount_inr).toFixed(2)}</dd>
              </div>
              <div className="flex justify-between text-slate-300">
                <dt>Platform Fee</dt>
                <dd>₹{Number(preview.customer_platform_fee_inr).toFixed(2)}</dd>
              </div>
              <div className="flex justify-between text-slate-300">
                <dt>Delivery ({preview.seller_groups.length} seller group{preview.seller_groups.length === 1 ? '' : 's'})</dt>
                <dd>₹{Number(preview.customer_delivery_charge_inr).toFixed(2)}</dd>
              </div>
              <div className="flex justify-between text-slate-300">
                <dt>GST</dt>
                <dd>₹{Number(preview.tax_inr).toFixed(2)}</dd>
              </div>
              <div className="flex justify-between border-t border-white/10 pt-3 text-base font-bold text-white">
                <dt>Total Payable</dt>
                <dd>₹{Number(preview.grand_total_inr).toFixed(2)}</dd>
              </div>
              {preview.seller_groups.length > 0 && preview.seller_groups.every((g) => g.serviceable !== false) && (
                <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2 text-[11px] text-emerald-100">
                  Delivery available to selected PIN code.
                </div>
              )}
            </dl>
          )}
        </div>

        {submitError && (
          <div className="mt-4 rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">
            {submitError}
          </div>
        )}

        <button
          type="button"
          disabled={submitting || !preview || !selectedAddressId || items.length === 0}
          onClick={() => void handlePlaceOrder()}
          className="mt-6 flex w-full items-center justify-center gap-2 rounded-lg bg-emerald-600 py-2.5 text-xs font-semibold text-white hover:bg-emerald-500 disabled:cursor-not-allowed disabled:bg-emerald-600/40"
        >
          <ShieldCheck className="h-4 w-4" />
          {submitting ? 'Creating Order...' : 'Place Standard Order'}
        </button>
      </div>
    </div>
  );
}

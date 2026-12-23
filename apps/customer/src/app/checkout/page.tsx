'use client';

import { useEffect, useState } from 'react';
import Link from 'next/link';
import { Lock, MapPin, ShieldCheck } from 'lucide-react';
import { calculateCheckoutSummary } from '@plaz/business-logic';
import {
  createBrowserSupabaseClient,
  createPaymentOrder,
  getDeliveryQuote,
  isSupabaseConfigured,
} from '@plaz/api';

export default function CheckoutPage() {
  const [subtotal, setSubtotal] = useState(650);
  // Decision #1: Zero promotional discounts at launch (DB constraint chk_orders_no_promo_subsidy).
  const discount = 0;
  const [deliveryCharge, setDeliveryCharge] = useState(40);
  const [weightKg, setWeightKg] = useState(1);
  const [orderType, setOrderType] = useState<'standard' | 'pre_order' | 'batch_order' | 'subscription'>('pre_order');
  const [method, setMethod] = useState<'upi' | 'card' | 'netbanking'>('upi');
  const [orderIdInput, setOrderIdInput] = useState('');
  const [allowEquivalentReplacement, setAllowEquivalentReplacement] = useState(false);
  const [actionLoading, setActionLoading] = useState(false);
  const [actionMsg, setActionMsg] = useState<string | null>(null);
  const [actionError, setActionError] = useState<string | null>(null);
  const [savedAddresses, setSavedAddresses] = useState<
    Array<{
      id: string;
      label: string;
      recipient_name: string;
      address_line_1: string;
      city: string;
      state: string;
      postal_code: string;
      is_default: boolean;
    }>
  >([]);
  const [selectedAddressId, setSelectedAddressId] = useState<string>('');

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    let active = true;
    void (async () => {
      const { data: userData } = await supabase.auth.getUser();
      if (!active || !userData.user) return;
      const { data: cust } = await supabase
        .from('customers')
        .select('id')
        .eq('user_id', userData.user.id)
        .maybeSingle();
      if (!active || !cust?.id) return;
      const { data } = await supabase
        .from('customer_addresses')
        .select('id, label, recipient_name, address_line_1, city, state, postal_code, is_default')
        .eq('customer_id', cust.id)
        .order('is_default', { ascending: false })
        .order('created_at', { ascending: false });
      if (!active || !data) return;
      setSavedAddresses(data);
      const preferred = data.find((a) => a.is_default) ?? data[0];
      if (preferred) setSelectedAddressId(preferred.id);
    })();
    return () => {
      active = false;
    };
  }, []);

  const summary = calculateCheckoutSummary({
    itemsSubtotalInr: subtotal,
    discountInr: discount,
    customerDeliveryChargeInr: deliveryCharge,
    taxInr: Math.round(Math.max(0, subtotal - discount) * 0.05 * 100) / 100,
    customerPlatformFeeRule: {
      id: 'checkout-fee',
      name: 'Customer Platform Fee',
      target: 'customer',
      feeType: 'fixed',
      value: 10,
      minFeeInr: 0,
      maxFeeInr: null,
      isActive: true,
    },
  });

  async function handleFetchQuote() {
    if (!isSupabaseConfigured()) {
      setActionError('Supabase Cloud is not configured.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setActionLoading(true);
    setActionError(null);
    setActionMsg(null);
    const res = await getDeliveryQuote(supabase, {
      scope: 'same_city',
      actualWeightKg: Math.max(0.1, weightKg),
    });
    if (res.error) {
      setActionError(`Delivery quote failed: ${res.error}`);
    } else {
      const charge = Number(res.data?.customer_delivery_charge_inr ?? res.data?.total_inr ?? deliveryCharge);
      if (Number.isFinite(charge)) setDeliveryCharge(charge);
      setActionMsg(`Live delivery quote applied (₹${charge.toFixed(2)}).`);
    }
    setActionLoading(false);
  }

  async function handleCreatePayment() {
    if (!orderIdInput.trim()) {
      setActionError('Enter a pending_payment Order UUID to invoke payments-create-order.');
      return;
    }
    if (!isSupabaseConfigured()) {
      setActionError('Supabase Cloud is not configured.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setActionLoading(true);
    setActionError(null);
    setActionMsg(null);
    const res = await createPaymentOrder(supabase, {
      orderId: orderIdInput.trim(),
      paymentMethod: method,
    });
    if (res.error) {
      setActionError(res.error);
    } else {
      setActionMsg(`Payment order response received: ${JSON.stringify(res.data)}`);
    }
    setActionLoading(false);
  }

  return (
    <div className="grid gap-6 lg:grid-cols-3">
      <div className="plaz-panel space-y-5 p-6 lg:col-span-2">
        <h1 className="text-xl font-semibold text-white">Checkout</h1>
        <p className="text-xs text-slate-400">
          Transparent checkout powered by <code className="text-slate-300">calculateCheckoutSummary()</code>.
          Orders trigger the <code className="text-slate-300">payments-create-order</code> Edge Function.
        </p>

        <div className="grid gap-3 sm:grid-cols-2">
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Order Type</span>
            <select
              value={orderType}
              onChange={(e) => setOrderType(e.target.value as typeof orderType)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            >
              <option value="standard">Standard Delivery</option>
              <option value="pre_order">Pre-Order</option>
              <option value="batch_order">Batch Order</option>
              <option value="subscription">Recurring Subscription</option>
            </select>
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Regulated Payment Method</span>
            <select
              value={method}
              onChange={(e) => setMethod(e.target.value as typeof method)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            >
              <option value="upi">UPI</option>
              <option value="card">Credit / Debit Card</option>
              <option value="netbanking">Net Banking</option>
            </select>
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Items Subtotal (₹)</span>
            <input
              type="number"
              min={0}
              value={subtotal}
              onChange={(e) => setSubtotal(Number(e.target.value) || 0)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Weight (kg) for Live Quote</span>
            <input
              type="number"
              min={0.1}
              step={0.1}
              value={weightKg}
              onChange={(e) => setWeightKg(Number(e.target.value) || 0.1)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Pending Order UUID (optional)</span>
            <input
              type="text"
              placeholder="UUID from orders table"
              value={orderIdInput}
              onChange={(e) => setOrderIdInput(e.target.value)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Delivery Charge (₹)</span>
            <input
              type="number"
              min={0}
              value={deliveryCharge}
              onChange={(e) => setDeliveryCharge(Number(e.target.value) || 0)}
              className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
            />
          </label>
        </div>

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

        <label className="flex cursor-pointer items-start gap-3 rounded-lg border border-sky-400/30 bg-sky-500/10 p-3.5 text-xs text-slate-100">
          <input
            type="checkbox"
            checked={allowEquivalentReplacement}
            onChange={(e) => setAllowEquivalentReplacement(e.target.checked)}
            className="mt-0.5 h-4 w-4 shrink-0"
          />
          <span>
            <strong className="text-sky-200">
              Equivalent-seller automatic replacement consent (Master Brief §8)
            </strong>
            <br />
            If the original seller cannot fulfil, allow PLAZ to automatically replace only with an
            exact-spec product having the <strong>same or higher verification tag</strong> (never
            downgraded; Organic requires independent evidence), <strong>same price, quantity, pack</strong>,
            and <strong>same or earlier delivery date</strong>. Any difference always asks for your
            approval first.
          </span>
        </label>

        <div className="flex items-start gap-2.5 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3 text-xs text-slate-300">
          <Lock className="mt-0.5 h-4 w-4 shrink-0 text-sky-400" />
          <span>
            Stored-value customer wallets are intentionally disabled pending regulatory compliance
            review. All payments route through regulated payment gateways. Delivery charges are not
            commissionable by default.
          </span>
        </div>
      </div>

      <div className="plaz-panel flex flex-col justify-between p-6">
        <div>
          <h2 className="text-sm font-semibold text-white">Order Summary</h2>
          <dl className="mt-4 space-y-2.5 text-xs">
            <div className="flex justify-between text-slate-300">
              <dt>Items Subtotal</dt>
              <dd>₹{summary.itemsSubtotalInr.toFixed(2)}</dd>
            </div>
            <div className="flex justify-between text-emerald-300">
              <dt>Promo Discount</dt>
              <dd>−₹{summary.discountInr.toFixed(2)}</dd>
            </div>
            <div className="flex justify-between text-slate-300">
              <dt>Platform Fee</dt>
              <dd>₹{summary.customerPlatformFeeInr.toFixed(2)}</dd>
            </div>
            <div className="flex justify-between text-slate-300">
              <dt>Delivery Charge</dt>
              <dd>₹{summary.customerDeliveryChargeInr.toFixed(2)}</dd>
            </div>
            <div className="flex justify-between text-slate-300">
              <dt>Estimated GST (5%)</dt>
              <dd>₹{summary.taxInr.toFixed(2)}</dd>
            </div>
            <div className="flex justify-between text-slate-400">
              <dt>Replacement Consent</dt>
              <dd className={allowEquivalentReplacement ? 'text-emerald-300' : 'text-amber-300'}>
                {allowEquivalentReplacement ? 'Opted In (strict rules)' : 'Ask Me First'}
              </dd>
            </div>
            <div className="flex justify-between border-t border-white/10 pt-3 text-base font-bold text-white">
              <dt>Total Payable</dt>
              <dd>₹{summary.grandTotalInr.toFixed(2)}</dd>
            </div>
          </dl>
        </div>

        {actionMsg && (
          <div className="mt-3 rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-[11px] text-emerald-100">
            {actionMsg}
          </div>
        )}
        {actionError && (
          <div className="mt-3 rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-[11px] text-rose-100">
            {actionError}
          </div>
        )}

        <div className="mt-6 space-y-2">
          <button
            type="button"
            disabled={actionLoading}
            onClick={() => void handleFetchQuote()}
            className="w-full rounded-lg border border-white/15 bg-white/5 py-2 text-xs font-medium text-slate-100 hover:bg-white/10 disabled:opacity-50"
          >
            Fetch Live Delivery Quote
          </button>
          <button
            type="button"
            disabled={actionLoading || !orderIdInput.trim()}
            onClick={() => void handleCreatePayment()}
            className="flex w-full items-center justify-center gap-2 rounded-lg bg-blue-600 py-2.5 text-xs font-semibold text-white hover:bg-blue-500 disabled:cursor-not-allowed disabled:bg-blue-600/50"
          >
            <ShieldCheck className="h-4 w-4" />
            {actionLoading ? 'Contacting backend...' : 'Initiate Payment Order (Test Mode)'}
          </button>
        </div>
      </div>
    </div>
  );
}

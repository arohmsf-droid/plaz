'use client';

import { useState } from 'react';
import { Lock, ShieldCheck } from 'lucide-react';
import { calculateCheckoutSummary } from '@plaz/business-logic';

export default function CheckoutPage() {
  const [subtotal, setSubtotal] = useState(650);
  const [discount, setDiscount] = useState(50);
  const [deliveryCharge, setDeliveryCharge] = useState(40);
  const [orderType, setOrderType] = useState<'standard' | 'pre_order' | 'batch_order' | 'subscription'>('pre_order');
  const [method, setMethod] = useState<'upi' | 'card' | 'netbanking'>('upi');
  const [allowEquivalentReplacement, setAllowEquivalentReplacement] = useState(false);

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
            <span className="mb-1 block">Promo Discount (₹)</span>
            <input
              type="number"
              min={0}
              value={discount}
              onChange={(e) => setDiscount(Number(e.target.value) || 0)}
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

        <button
          type="button"
          disabled
          className="mt-6 flex w-full items-center justify-center gap-2 rounded-lg bg-blue-600/60 py-2.5 text-xs font-semibold text-white disabled:cursor-not-allowed"
        >
          <ShieldCheck className="h-4 w-4" />
          Connect Payment Gateway to Pay
        </button>
      </div>
    </div>
  );
}

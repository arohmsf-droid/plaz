'use client';

import { useState } from 'react';
import { Calculator } from 'lucide-react';
import { calculateSellerSettlement } from '@plaz/business-logic';

export function CommercialSimulator() {
  const [subtotal, setSubtotal] = useState(1000);
  const [promoDiscount, setPromoDiscount] = useState(100);
  const [platformSubsidy, setPlatformSubsidy] = useState(50);
  const [commissionPct, setCommissionPct] = useState(10);
  const [sellerPlatformFee, setSellerPlatformFee] = useState(15);
  const [sellerDeliveryShare, setSellerDeliveryShare] = useState(35);
  const [refunded, setRefunded] = useState(0);

  const result = calculateSellerSettlement({
    orderItemSubtotalInr: subtotal,
    promotionalDiscountInr: promoDiscount,
    platformSubsidyInr: platformSubsidy,
    commissionRule: {
      id: 'sim-comm',
      name: 'Simulator Commission',
      categoryId: null,
      sellerId: null,
      commissionType: 'percentage',
      value: commissionPct,
      isActive: true,
    },
    sellerPlatformFeeRule: {
      id: 'sim-fee',
      name: 'Simulator Platform Fee',
      target: 'seller',
      feeType: 'fixed',
      value: sellerPlatformFee,
      minFeeInr: 0,
      maxFeeInr: null,
      isActive: true,
    },
    sellerDeliveryShareInr: sellerDeliveryShare,
    refundedAmountInr: refunded,
  });

  const numInput = (label: string, val: number, set: (n: number) => void) => (
    <label className="block text-[11px] text-slate-300">
      <span className="mb-1 block text-slate-400">{label}</span>
      <input
        type="number"
        min={0}
        value={val}
        onChange={(e) => set(Number(e.target.value) || 0)}
        className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-xs text-white outline-none focus:border-sky-400"
      />
    </label>
  );

  return (
    <div className="plaz-panel p-5">
      <div className="mb-4 flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Calculator className="h-4 w-4 text-sky-400" />
          <h2 className="text-sm font-semibold text-white">
            Seller Settlement &amp; Margin Simulator
          </h2>
        </div>
        <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
          Powered by @plaz/business-logic
        </span>
      </div>

      <div className="grid gap-3 sm:grid-cols-2 lg:grid-cols-4">
        {numInput('Order Item Subtotal (₹)', subtotal, setSubtotal)}
        {numInput('Promo Discount (₹)', promoDiscount, setPromoDiscount)}
        {numInput('Platform Subsidy (₹)', platformSubsidy, setPlatformSubsidy)}
        {numInput('Seller Commission (%)', commissionPct, setCommissionPct)}
        {numInput('Seller Platform Fee (₹)', sellerPlatformFee, setSellerPlatformFee)}
        {numInput('Seller Delivery Share (₹)', sellerDeliveryShare, setSellerDeliveryShare)}
        {numInput('Refund Deducted (₹)', refunded, setRefunded)}
      </div>

      <div className="mt-5 grid gap-3 border-t border-white/10 pt-4 sm:grid-cols-3 lg:grid-cols-4">
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
          <div className="text-[10px] uppercase tracking-wider text-slate-400">Commission</div>
          <div className="mt-1 text-base font-semibold text-white">
            −₹{result.commissionInr.toFixed(2)}
          </div>
        </div>
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
          <div className="text-[10px] uppercase tracking-wider text-slate-400">Platform Fee</div>
          <div className="mt-1 text-base font-semibold text-white">
            −₹{result.sellerPlatformFeeInr.toFixed(2)}
          </div>
        </div>
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-3">
          <div className="text-[10px] uppercase tracking-wider text-slate-400">Delivery Share</div>
          <div className="mt-1 text-base font-semibold text-white">
            −₹{result.sellerDeliveryShareInr.toFixed(2)}
          </div>
        </div>
        <div className="rounded-lg border border-emerald-400/35 bg-emerald-500/10 p-3">
          <div className="text-[10px] uppercase tracking-wider text-emerald-200">
            Net Seller Payout
          </div>
          <div className="mt-1 text-lg font-bold text-white">
            ₹{result.netSellerPayoutInr.toFixed(2)}
          </div>
        </div>
      </div>
    </div>
  );
}

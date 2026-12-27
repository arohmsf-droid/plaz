'use client';

import { useState } from 'react';
import { CreditCard, Lock, RefreshCw } from 'lucide-react';
import {
  checkOrderPaymentEligibility,
  createBrowserSupabaseClient,
  fetchCustomerPaymentStatus,
  initiateCustomerOrderPayment,
  verifyCustomerPaymentCallback,
  type CustomerPaymentSummary,
} from '@plaz/api';

interface RazorpayCheckoutResponse {
  razorpay_order_id: string;
  razorpay_payment_id: string;
  razorpay_signature: string;
}

interface RazorpayCheckoutOptions {
  key: string;
  amount: number;
  currency: string;
  name: string;
  order_id: string;
  handler: (response: RazorpayCheckoutResponse) => void;
  modal?: { ondismiss?: () => void };
}

declare global {
  interface Window {
    Razorpay?: new (options: RazorpayCheckoutOptions) => { open: () => void };
  }
}

function loadRazorpayCheckoutScript(): Promise<boolean> {
  if (typeof window === 'undefined') return Promise.resolve(false);
  if (window.Razorpay) return Promise.resolve(true);
  return new Promise((resolve) => {
    const script = document.createElement('script');
    script.src = 'https://checkout.razorpay.com/v1/checkout.js';
    script.async = true;
    script.onload = () => resolve(Boolean(window.Razorpay));
    script.onerror = () => resolve(false);
    document.body.appendChild(script);
  });
}

interface Props {
  orderId: string;
  orderStatus: string;
  payment?: CustomerPaymentSummary & { expires_at?: string | null };
  onRefresh: () => Promise<void>;
}

export function CustomerOrderPaymentPanel({ orderId, orderStatus, payment, onRefresh }: Props) {
  const [busy, setBusy] = useState(false);
  const [eligibilityMsg, setEligibilityMsg] = useState<string | null>(null);
  const [payableAmount, setPayableAmount] = useState<number | null>(null);
  const [serverPaymentStatus, setServerPaymentStatus] = useState<string | null>(null);
  const [expiresAt, setExpiresAt] = useState<string | null>(payment?.expires_at ?? null);
  const [error, setError] = useState<string | null>(null);
  const [statusMsg, setStatusMsg] = useState<string | null>(null);
  const [idemKey, setIdemKey] = useState(() => `cust_${orderId.slice(0, 8)}_${Date.now()}`);

  const effectiveExpiresAt = expiresAt ?? payment?.expires_at ?? null;
  const effectiveStatus = serverPaymentStatus ?? payment?.status ?? null;
  const isExpired =
    effectiveStatus === 'initiated' &&
    effectiveExpiresAt !== null &&
    new Date(effectiveExpiresAt).getTime() <= Date.now();
  const isPaid =
    effectiveStatus === 'captured' ||
    effectiveStatus === 'partially_refunded' ||
    effectiveStatus === 'refunded';
  const isCancelled = orderStatus === 'cancelled';
  const isPendingPayment = orderStatus === 'pending_payment' && !isPaid;
  const canRetry = effectiveStatus === 'failed' || isExpired;

  async function refreshStatus() {
    if (busy) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    const res = await fetchCustomerPaymentStatus(supabase, orderId);
    setBusy(false);
    if (res.error || !res.data) {
      setError(res.error ?? 'Unable to refresh payment status.');
      return;
    }
    const pay = res.data.payment as { status?: string; expires_at?: string | null } | null;
    if (pay?.status) setServerPaymentStatus(pay.status);
    if (pay?.expires_at) setExpiresAt(pay.expires_at);
    setStatusMsg(pay?.status ? `Server payment status: ${pay.status}.` : 'No payment attempt initiated yet.');
    await onRefresh();
  }

  async function checkAndPay() {
    if (busy) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    setStatusMsg(null);

    const elig = await checkOrderPaymentEligibility(supabase, orderId);
    if (elig.error || !elig.data?.allowed) {
      setBusy(false);
      setEligibilityMsg(elig.data?.reason ?? elig.error ?? 'Order is not eligible for payment.');
      return;
    }

    setPayableAmount(elig.data.payable_amount_inr ?? null);
    const res = await initiateCustomerOrderPayment(supabase, orderId, idemKey, 'upi');
    if (res.error || !res.data) {
      setBusy(false);
      setError(res.error ?? 'Unable to initiate payment.');
      return;
    }

    setServerPaymentStatus(res.data.payment.status);
    if (!res.data.gatewayConfigured || !res.data.publicKeyId || !res.data.payment.gateway_order_id) {
      setBusy(false);
      setStatusMsg(
        `Payment attempt initiated for ₹${res.data.payment.amount_inr.toFixed(2)} (sandbox gateway credentials not configured locally).`,
      );
      await onRefresh();
      return;
    }

    const loaded = await loadRazorpayCheckoutScript();
    if (!loaded || !window.Razorpay) {
      setBusy(false);
      setError('Unable to load Razorpay Hosted Checkout script.');
      return;
    }

    const amountPaise = Math.round(res.data.payment.amount_inr * 100);
    const rzp = new window.Razorpay({
      key: res.data.publicKeyId,
      amount: amountPaise,
      currency: 'INR',
      name: 'PLAZ Marketplace',
      order_id: res.data.payment.gateway_order_id,
      handler: (response) => {
        void (async () => {
          const ver = await verifyCustomerPaymentCallback(supabase, {
            orderId,
            gatewayOrderId: response.razorpay_order_id,
            gatewayPaymentId: response.razorpay_payment_id,
            signature: response.razorpay_signature,
          });
          setBusy(false);
          if (ver.error || !ver.data) {
            setError(ver.error ?? 'Server callback verification failed.');
          } else {
            setStatusMsg(`Callback verified: server status is ${ver.data.status}.`);
          }
          await refreshStatus();
        })();
      },
      modal: {
        ondismiss: () => {
          setBusy(false);
          setStatusMsg('Checkout closed. Click Refresh Status to check server confirmation.');
        },
      },
    });
    rzp.open();
  }

  function retryWithNewKey() {
    if (!canRetry) return;
    setIdemKey(`cust_${orderId.slice(0, 8)}_${Date.now()}`);
    setError(null);
    setStatusMsg(null);
    setEligibilityMsg(null);
  }

  if (isCancelled) {
    return (
      <div className="rounded border border-white/10 bg-white/5 p-2 text-[11px] text-slate-400">
        Payment disabled: order is cancelled.
      </div>
    );
  }

  if (isPaid) {
    return (
      <div className="rounded border border-emerald-400/25 bg-emerald-500/10 p-2 text-[11px] text-emerald-100">
        Payment status: <strong>{effectiveStatus}</strong> ({payment?.gateway_name ?? 'verified'})
      </div>
    );
  }

  if (!isPendingPayment) return null;

  return (
    <div className="space-y-2 rounded border border-sky-400/20 bg-sky-500/5 p-2.5 text-[11px]">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <span className="inline-flex items-center gap-1.5 text-sky-100">
          <Lock className="h-3.5 w-3.5" />
          <span>
            {isExpired
              ? 'Payment attempt expired. You may retry safely.'
              : effectiveStatus === 'failed'
                ? 'Previous payment failed. You may retry safely.'
                : effectiveStatus === 'initiated'
                  ? `Payment attempt pending confirmation${expiresAt ? ` (expires ${new Date(expiresAt).toLocaleTimeString('en-IN')})` : ''}.`
                  : 'Authoritative server-verified checkout.'}
          </span>
        </span>
        <div className="flex items-center gap-2">
          <button
            type="button"
            disabled={busy}
            onClick={() => void refreshStatus()}
            className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
          >
            <RefreshCw className={busy ? 'h-3 w-3 animate-spin' : 'h-3 w-3'} />
            Refresh Status
          </button>
          {canRetry && (
            <button
              type="button"
              onClick={retryWithNewKey}
              className="rounded border border-amber-400/30 bg-amber-500/15 px-2 py-1 text-amber-100 hover:bg-amber-500/25"
            >
              Retry Payment
            </button>
          )}
          <button
            type="button"
            disabled={busy || (effectiveStatus === 'initiated' && !isExpired)}
            onClick={() => void checkAndPay()}
            className="inline-flex items-center gap-1 rounded bg-emerald-600 px-3 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
          >
            <CreditCard className="h-3 w-3" />
            {payableAmount !== null ? `Pay ₹${payableAmount.toFixed(2)}` : 'Pay Now'}
          </button>
        </div>
      </div>
      {eligibilityMsg && <div className="text-amber-200">Payment not ready: {eligibilityMsg}</div>}
      {error && <div className="text-rose-200">{error}</div>}
      {statusMsg && <div className="text-emerald-200">{statusMsg}</div>}
    </div>
  );
}

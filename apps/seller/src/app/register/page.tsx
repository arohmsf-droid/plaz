'use client';

import { useState, type FormEvent } from 'react';
import Link from 'next/link';
import { maskPan, sellerOnboardingSchema } from '@plaz/validation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

const SELLER_AGREEMENT_VERSION = '2026-v1';

export default function SellerRegisterPage() {
  const [form, setForm] = useState({
    businessName: '',
    legalEntityName: '',
    legalEntityType: 'individual',
    email: '',
    phone: '+91',
    addressLine1: '',
    city: '',
    state: '',
    postalCode: '',
    separatePickup: false,
    pickupAddressLine1: '',
    pickupCity: '',
    pickupState: '',
    pickupPostalCode: '',
    pan: '',
    fssaiLicenseNumber: '',
    gstin: '',
    payoutAccountLast4: '',
    payoutIfsc: '',
    agreementAccepted: false,
  });
  const [status, setStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setStatus(null);
    const parsed = sellerOnboardingSchema.safeParse({
      businessName: form.businessName,
      legalEntityName: form.legalEntityName || undefined,
      legalEntityType: form.legalEntityType || undefined,
      email: form.email,
      phone: form.phone,
      addressLine1: form.addressLine1 || undefined,
      city: form.city,
      state: form.state,
      postalCode: form.postalCode,
      pickupAddressLine1: form.separatePickup ? form.pickupAddressLine1 || undefined : undefined,
      pickupCity: form.separatePickup ? form.pickupCity || undefined : undefined,
      pickupState: form.separatePickup ? form.pickupState || undefined : undefined,
      pickupPostalCode: form.separatePickup ? form.pickupPostalCode || undefined : undefined,
      pan: form.pan || undefined,
      fssaiLicenseNumber: form.fssaiLicenseNumber || undefined,
      gstin: form.gstin || undefined,
      payoutAccountLast4: form.payoutAccountLast4 || undefined,
      payoutIfsc: form.payoutIfsc || undefined,
      agreementAccepted: form.agreementAccepted,
    });
    if (!parsed.success) {
      setStatus({ type: 'err', msg: parsed.error.issues[0]?.message ?? 'Validation failed.' });
      return;
    }
    if (!isSupabaseConfigured()) {
      setStatus({
        type: 'ok',
        msg: 'Validation passed! Connect Supabase Cloud in apps/seller/.env.local to submit onboarding to public.sellers.',
      });
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { data: userData } = await supabase.auth.getUser();
    if (!userData.user) {
      setStatus({ type: 'err', msg: 'Sign in first before submitting your seller business profile.' });
      return;
    }
    const slug = parsed.data.businessName.toLowerCase().replace(/[^a-z0-9]+/g, '-');
    const maskedPan = maskPan(parsed.data.pan);
    const acceptedAt = new Date().toISOString();

    const { error } = await supabase.from('sellers').insert({
      user_id: userData.user.id,
      business_name: parsed.data.businessName,
      legal_entity_name: parsed.data.legalEntityName ?? null,
      legal_entity_type: parsed.data.legalEntityType ?? null,
      slug: `${slug}-${Date.now().toString().slice(-4)}`,
      business_email: parsed.data.email,
      business_phone: parsed.data.phone,
      address_line_1: parsed.data.addressLine1 ?? parsed.data.city,
      city: parsed.data.city,
      state: parsed.data.state,
      postal_code: parsed.data.postalCode,
      pickup_address_line_1: form.separatePickup ? parsed.data.pickupAddressLine1 ?? null : parsed.data.addressLine1 ?? null,
      pickup_city: form.separatePickup ? parsed.data.pickupCity ?? null : parsed.data.city,
      pickup_state: form.separatePickup ? parsed.data.pickupState ?? null : parsed.data.state,
      pickup_postal_code: form.separatePickup ? parsed.data.pickupPostalCode ?? null : parsed.data.postalCode,
      pan_masked: maskedPan,
      fssai_license_number: parsed.data.fssaiLicenseNumber ?? null,
      gstin: parsed.data.gstin ?? null,
      payout_account_last4: parsed.data.payoutAccountLast4 ?? null,
      payout_ifsc: parsed.data.payoutIfsc ?? null,
      agreement_accepted_at: acceptedAt,
      agreement_version: SELLER_AGREEMENT_VERSION,
      status: 'pending',
    });
    if (error) {
      setStatus({ type: 'err', msg: error.message });
    } else {
      setStatus({ type: 'ok', msg: 'Seller profile submitted with status PENDING for PLAZ verification.' });
    }
  }

  return (
    <main className="mx-auto max-w-2xl px-4 py-10">
      <div className="plaz-panel p-7">
        <Link href="/seller" className="text-xs text-emerald-300 hover:underline">
          ← Back to Seller Portal
        </Link>
        <h1 className="mt-2 text-2xl font-semibold text-white">Seller Onboarding &amp; KYC Intake</h1>
        <p className="mt-1 text-xs text-slate-400">
          Validated via <code className="text-slate-300">@plaz/validation</code>. New sellers always
          start as <strong>pending</strong> (enforced by PostgreSQL trigger). Only masked PAN and
          bank last-4 digits are stored in the seller profile; upload full KYC evidence securely
          under the KYC section.
        </p>

        {status && (
          <div
            className={`mt-4 rounded-lg border p-3 text-xs ${
              status.type === 'ok'
                ? 'border-emerald-400/35 bg-emerald-500/15 text-emerald-100'
                : 'border-red-400/35 bg-red-500/15 text-red-100'
            }`}
          >
            {status.msg}
          </div>
        )}

        <form onSubmit={onSubmit} className="mt-5 grid gap-4 sm:grid-cols-2">
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Business Name *</span>
            <input required value={form.businessName} onChange={(e) => setForm((p) => ({ ...p, businessName: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Legal Entity Name</span>
            <input value={form.legalEntityName} onChange={(e) => setForm((p) => ({ ...p, legalEntityName: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Legal Entity Type</span>
            <select value={form.legalEntityType} onChange={(e) => setForm((p) => ({ ...p, legalEntityType: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white">
              <option value="individual">Individual / Farmer</option>
              <option value="sole_proprietorship">Sole Proprietorship</option>
              <option value="partnership">Partnership</option>
              <option value="llp">LLP</option>
              <option value="private_limited">Private Limited</option>
              <option value="fpo_cooperative">FPO / Cooperative</option>
              <option value="other">Other</option>
            </select>
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Business Email *</span>
            <input required type="email" value={form.email} onChange={(e) => setForm((p) => ({ ...p, email: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Phone (+91...) *</span>
            <input required value={form.phone} onChange={(e) => setForm((p) => ({ ...p, phone: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Business Address *</span>
            <input required value={form.addressLine1} onChange={(e) => setForm((p) => ({ ...p, addressLine1: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">City *</span>
            <input required value={form.city} onChange={(e) => setForm((p) => ({ ...p, city: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">State *</span>
            <input required value={form.state} onChange={(e) => setForm((p) => ({ ...p, state: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">6-digit Business PIN *</span>
            <input required maxLength={6} value={form.postalCode} onChange={(e) => setForm((p) => ({ ...p, postalCode: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">PAN (stored masked)</span>
            <input maxLength={10} placeholder="ABCDE1234F" value={form.pan} onChange={(e) => setForm((p) => ({ ...p, pan: e.target.value.toUpperCase() }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">FSSAI License (14 digits)</span>
            <input maxLength={14} value={form.fssaiLicenseNumber} onChange={(e) => setForm((p) => ({ ...p, fssaiLicenseNumber: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">GSTIN (15 chars, optional)</span>
            <input maxLength={15} value={form.gstin} onChange={(e) => setForm((p) => ({ ...p, gstin: e.target.value.toUpperCase() }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Bank Account Last 4 Digits (optional)</span>
            <input maxLength={4} placeholder="1234" value={form.payoutAccountLast4} onChange={(e) => setForm((p) => ({ ...p, payoutAccountLast4: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">Bank IFSC (optional)</span>
            <input maxLength={11} placeholder="HDFC0001234" value={form.payoutIfsc} onChange={(e) => setForm((p) => ({ ...p, payoutIfsc: e.target.value.toUpperCase() }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>

          <label className="flex items-center gap-2 text-xs text-slate-300 sm:col-span-2">
            <input
              type="checkbox"
              checked={form.separatePickup}
              onChange={(e) => setForm((p) => ({ ...p, separatePickup: e.target.checked }))}
            />
            Pickup address / PIN is different from business address
          </label>

          {form.separatePickup && (
            <>
              <label className="block text-xs text-slate-300">
                <span className="mb-1 block">Pickup Address</span>
                <input required value={form.pickupAddressLine1} onChange={(e) => setForm((p) => ({ ...p, pickupAddressLine1: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
              </label>
              <label className="block text-xs text-slate-300">
                <span className="mb-1 block">Pickup City</span>
                <input required value={form.pickupCity} onChange={(e) => setForm((p) => ({ ...p, pickupCity: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
              </label>
              <label className="block text-xs text-slate-300">
                <span className="mb-1 block">Pickup State</span>
                <input required value={form.pickupState} onChange={(e) => setForm((p) => ({ ...p, pickupState: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
              </label>
              <label className="block text-xs text-slate-300">
                <span className="mb-1 block">6-digit Pickup PIN</span>
                <input required maxLength={6} value={form.pickupPostalCode} onChange={(e) => setForm((p) => ({ ...p, pickupPostalCode: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
              </label>
            </>
          )}

          <label className="flex items-start gap-2 rounded-lg border border-white/10 bg-plaz-navy-950/50 p-3 text-xs text-slate-300 sm:col-span-2">
            <input
              type="checkbox"
              checked={form.agreementAccepted}
              onChange={(e) => setForm((p) => ({ ...p, agreementAccepted: e.target.checked }))}
              className="mt-0.5"
            />
            <span>
              I confirm the submitted business details are accurate and accept the PLAZ Seller
              Agreement ({SELLER_AGREEMENT_VERSION}), including compliance, quality, and malware
              verification requirements.
            </span>
          </label>

          <div className="sm:col-span-2">
            <button
              type="submit"
              className="w-full rounded-lg bg-emerald-600 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500"
            >
              Validate &amp; Submit Seller Application
            </button>
          </div>
        </form>
      </div>
    </main>
  );
}

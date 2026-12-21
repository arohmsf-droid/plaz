'use client';

import { useState, type FormEvent } from 'react';
import Link from 'next/link';
import { sellerOnboardingSchema } from '@plaz/validation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

export default function SellerRegisterPage() {
  const [form, setForm] = useState({
    businessName: '',
    email: '',
    phone: '+91',
    addressLine1: '',
    city: '',
    state: '',
    postalCode: '',
    fssaiLicenseNumber: '',
    gstin: '',
  });
  const [status, setStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setStatus(null);
    const parsed = sellerOnboardingSchema.safeParse({
      ...form,
      fssaiLicenseNumber: form.fssaiLicenseNumber || undefined,
      gstin: form.gstin || undefined,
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
    const { error } = await supabase.from('sellers').insert({
      user_id: userData.user.id,
      business_name: parsed.data.businessName,
      slug: `${slug}-${Date.now().toString().slice(-4)}`,
      business_email: parsed.data.email,
      business_phone: parsed.data.phone,
      address_line_1: parsed.data.addressLine1 ?? parsed.data.city,
      city: parsed.data.city,
      state: parsed.data.state,
      postal_code: parsed.data.postalCode,
      fssai_license_number: parsed.data.fssaiLicenseNumber ?? null,
      gstin: parsed.data.gstin ?? null,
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
          start as <strong>pending</strong> (enforced by PostgreSQL trigger).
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
          {[
            { key: 'businessName', label: 'Business Name', req: true },
            { key: 'email', label: 'Business Email', req: true },
            { key: 'phone', label: 'Phone (+91...)', req: true },
            { key: 'addressLine1', label: 'Facility Address', req: true },
            { key: 'city', label: 'City', req: true },
            { key: 'state', label: 'State', req: true },
            { key: 'postalCode', label: '6-digit Postal Code', req: true },
            { key: 'fssaiLicenseNumber', label: 'FSSAI License (14 digits)', req: false },
            { key: 'gstin', label: 'GSTIN (15 chars, optional)', req: false },
          ].map((f) => (
            <label key={f.key} className="block text-xs text-slate-300">
              <span className="mb-1 block">{f.label}</span>
              <input
                required={f.req}
                value={form[f.key as keyof typeof form]}
                onChange={(e) => setForm((p) => ({ ...p, [f.key]: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
          ))}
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

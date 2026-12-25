'use client';

import { useEffect, useState, type FormEvent } from 'react';
import Link from 'next/link';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  registerDeliveryPartner,
  type PartnerType,
} from '@plaz/api';
import { PartnerKycPanel } from '@/components/PartnerKycPanel';

interface HubOption {
  id: string;
  code: string;
  name: string;
}

export default function PartnerRegisterPage() {
  const [authUserId, setAuthUserId] = useState<string | null>(null);
  const [authEmail, setAuthEmail] = useState('');
  const [authPassword, setAuthPassword] = useState('');
  const [authBusy, setAuthBusy] = useState(false);
  const [authMsg, setAuthMsg] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [partnerType, setPartnerType] = useState<PartnerType>('individual');
  const [form, setForm] = useState({
    businessName: '',
    vehicleType: 'bike',
    vehicleRegistration: '',
    hasColdBox: false,
    capacityKg: '30',
    drivingLicence: '',
    emergencyContact: '',
    operatingPins: '',
    homeHubId: '',
  });
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    void supabase.auth.getUser().then(({ data }) => {
      setAuthUserId(data.user?.id ?? null);
    });
    void supabase
      .from('collection_hubs')
      .select('id,code,name')
      .eq('is_active', true)
      .order('code')
      .then(({ data }) => {
        if (data) setHubs(data as HubOption[]);
      });
  }, []);

  async function onSignUp(e: FormEvent) {
    e.preventDefault();
    setAuthMsg(null);
    if (!isSupabaseConfigured()) {
      setAuthMsg({ type: 'err', msg: 'Supabase Cloud is not configured.' });
      return;
    }
    if (!authEmail.trim() || authPassword.length < 8) {
      setAuthMsg({ type: 'err', msg: 'Enter a valid email and a password of at least 8 characters.' });
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setAuthBusy(true);
    const { data, error } = await supabase.auth.signUp({
      email: authEmail.trim(),
      password: authPassword,
    });
    setAuthBusy(false);
    if (error) {
      setAuthMsg({ type: 'err', msg: error.message });
      return;
    }
    if (data.user?.identities && data.user.identities.length === 0) {
      setAuthMsg({
        type: 'err',
        msg: 'An account with this email already exists. Please sign in instead.',
      });
      return;
    }
    if (data.session?.user) {
      setAuthUserId(data.session.user.id);
      setAuthMsg({ type: 'ok', msg: 'Account created and signed in. Complete your partner application below.' });
    } else {
      setAuthMsg({
        type: 'ok',
        msg: 'Account created. Please verify your email address, then sign in to submit your partner application.',
      });
    }
  }

  async function onSubmit(e: FormEvent) {
    e.preventDefault();
    setStatus(null);
    if (!isSupabaseConfigured()) {
      setStatus({ type: 'ok', msg: 'Connect Supabase Cloud to submit partner registration.' });
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const pins = form.operatingPins
      .split(/[,\s]+/)
      .map((s) => s.trim())
      .filter((s) => /^\d{6}$/.test(s));

    setBusy(true);
    const res = await registerDeliveryPartner(supabase, {
      partnerType,
      vehicleType: form.vehicleType,
      vehicleRegistration: form.vehicleRegistration || undefined,
      hasColdBox: form.hasColdBox,
      capacityKg: form.capacityKg ? Number(form.capacityKg) : null,
      businessName: partnerType === 'individual' ? undefined : form.businessName || undefined,
      drivingLicence: partnerType === 'individual' ? form.drivingLicence || undefined : undefined,
      emergencyContact: form.emergencyContact || undefined,
      operatingPostalCodes: pins,
      homeHubId: form.homeHubId || undefined,
    });
    setBusy(false);

    if (res.error || !res.data) {
      setStatus({ type: 'err', msg: res.error ?? 'Registration failed.' });
      return;
    }
    setStatus({
      type: 'ok',
      msg: `Partner application ${res.data.partner_code} created with status PENDING. Upload mandatory KYC documents below for Admin review.`,
    });
  }

  return (
    <main className="mx-auto max-w-2xl space-y-5 px-4 py-10">
      <div className="plaz-panel p-6">
        <Link href="/login" className="text-xs text-sky-300 hover:underline">
          ← Back to Partner Login
        </Link>
        <h1 className="mt-2 text-2xl font-semibold text-white">Delivery Partner Onboarding</h1>
        <p className="mt-1 text-xs text-slate-400">
          All new applications start as <strong>pending / offline</strong>. Full driving licence
          numbers are masked before storage; upload KYC evidence privately below.
        </p>

        {!authUserId && (
          <form onSubmit={onSignUp} className="mt-4 space-y-3 rounded border border-white/10 bg-plaz-navy-950/60 p-4 text-xs">
            <div className="font-semibold text-white">Step 1: Create Partner Account</div>
            <p className="text-slate-400">
              Already registered?{' '}
              <Link href="/login" className="text-sky-300 underline">
                Sign in here
              </Link>
              .
            </p>
            {authMsg && (
              <div
                className={`rounded border p-2.5 ${
                  authMsg.type === 'ok'
                    ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-100'
                    : 'border-rose-400/30 bg-rose-500/15 text-rose-100'
                }`}
              >
                {authMsg.msg}
              </div>
            )}
            <div className="grid gap-2 sm:grid-cols-2">
              <input
                type="email"
                required
                placeholder="Account email"
                value={authEmail}
                onChange={(e) => setAuthEmail(e.target.value)}
                className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
              />
              <input
                type="password"
                required
                minLength={8}
                placeholder="Password (min 8 chars)"
                value={authPassword}
                onChange={(e) => setAuthPassword(e.target.value)}
                className="rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
              />
            </div>
            <button
              type="submit"
              disabled={authBusy}
              className="rounded bg-sky-600 px-4 py-1.5 font-semibold text-white hover:bg-sky-500 disabled:opacity-50"
            >
              {authBusy ? 'Creating account...' : 'Create Account'}
            </button>
          </form>
        )}

        {status && (
          <div
            className={`mt-4 rounded border p-3 text-xs ${
              status.type === 'ok'
                ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-100'
                : 'border-rose-400/30 bg-rose-500/15 text-rose-100'
            }`}
          >
            {status.msg}
          </div>
        )}

        <form onSubmit={onSubmit} className="mt-4 grid gap-3 sm:grid-cols-2 text-xs">
          <label className="text-slate-300">
            <span className="mb-1 block">Partner Type *</span>
            <select
              value={partnerType}
              onChange={(e) => setPartnerType(e.target.value as PartnerType)}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            >
              <option value="individual">Individual Delivery Partner</option>
              <option value="fleet_operator">Fleet Operator</option>
              <option value="logistics_company">Logistics Company</option>
            </select>
          </label>
          {partnerType !== 'individual' && (
            <label className="text-slate-300">
              <span className="mb-1 block">Legal Business Name *</span>
              <input
                required
                value={form.businessName}
                onChange={(e) => setForm((p) => ({ ...p, businessName: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
              />
            </label>
          )}
          <label className="text-slate-300">
            <span className="mb-1 block">Vehicle Type *</span>
            <select
              value={form.vehicleType}
              onChange={(e) => setForm((p) => ({ ...p, vehicleType: e.target.value }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            >
              <option value="bike">Bike / Scooter</option>
              <option value="ev_van">EV Van</option>
              <option value="refrigerated_van">Refrigerated Van</option>
              <option value="truck">Truck</option>
            </select>
          </label>
          <label className="text-slate-300">
            <span className="mb-1 block">Vehicle Registration No.</span>
            <input
              placeholder="KA01AB1234"
              value={form.vehicleRegistration}
              onChange={(e) => setForm((p) => ({ ...p, vehicleRegistration: e.target.value.toUpperCase() }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            />
          </label>
          <label className="text-slate-300">
            <span className="mb-1 block">Capacity (kg)</span>
            <input
              type="number"
              min="1"
              value={form.capacityKg}
              onChange={(e) => setForm((p) => ({ ...p, capacityKg: e.target.value }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            />
          </label>
          {partnerType === 'individual' && (
            <label className="text-slate-300">
              <span className="mb-1 block">Driving Licence (stored masked)</span>
              <input
                value={form.drivingLicence}
                onChange={(e) => setForm((p) => ({ ...p, drivingLicence: e.target.value.toUpperCase() }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
              />
            </label>
          )}
          <label className="text-slate-300">
            <span className="mb-1 block">Emergency Contact</span>
            <input
              placeholder="+91..."
              value={form.emergencyContact}
              onChange={(e) => setForm((p) => ({ ...p, emergencyContact: e.target.value }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            />
          </label>
          <label className="text-slate-300">
            <span className="mb-1 block">Operating PIN Codes (comma-separated)</span>
            <input
              placeholder="560038, 560008"
              value={form.operatingPins}
              onChange={(e) => setForm((p) => ({ ...p, operatingPins: e.target.value }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            />
          </label>
          <label className="text-slate-300">
            <span className="mb-1 block">Preferred Home Hub</span>
            <select
              value={form.homeHubId}
              onChange={(e) => setForm((p) => ({ ...p, homeHubId: e.target.value }))}
              className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-white"
            >
              <option value="">Select hub (optional)</option>
              {hubs.map((h) => (
                <option key={h.id} value={h.id}>
                  {h.code} — {h.name}
                </option>
              ))}
            </select>
          </label>
          <label className="flex items-center gap-2 text-slate-300 sm:col-span-2">
            <input
              type="checkbox"
              checked={form.hasColdBox}
              onChange={(e) => setForm((p) => ({ ...p, hasColdBox: e.target.checked }))}
            />
            Vehicle has cold-box / temperature-controlled storage
          </label>
          <div className="sm:col-span-2">
            <button
              type="submit"
              disabled={busy}
              className="w-full rounded-lg bg-emerald-600 py-2.5 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
            >
              {busy ? 'Submitting...' : 'Submit Partner Application'}
            </button>
          </div>
        </form>
      </div>

      <PartnerKycPanel />
    </main>
  );
}

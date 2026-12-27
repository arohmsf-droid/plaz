'use client';

import { useEffect, useState, type FormEvent } from 'react';
import Link from 'next/link';
import { Eye, EyeOff } from 'lucide-react';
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

function mapAuthErrorMessage(raw: string): string {
  const lower = raw.toLowerCase();
  if (lower.includes('rate limit') || lower.includes('over_email_send_rate_limit')) {
    return 'Too many verification emails have been requested. Please wait before trying again.';
  }
  if (lower.includes('already registered') || lower.includes('already exists')) {
    return 'An account with this email may already exist. Please sign in or use account recovery.';
  }
  if (lower.includes('invalid email') || lower.includes('email_address_invalid')) {
    return 'Enter a valid email address.';
  }
  if (lower.includes('weak password') || lower.includes('password should be') || lower.includes('password must')) {
    return 'Your password must meet the minimum requirements.';
  }
  if (lower.includes('failed to fetch') || lower.includes('network')) {
    return 'Unable to connect. Please check your connection and try again.';
  }
  return raw;
}

export default function PartnerRegisterPage() {
  const [authUserId, setAuthUserId] = useState<string | null>(null);
  const [signedInEmail, setSignedInEmail] = useState<string | null>(null);
  const [signingOut, setSigningOut] = useState(false);
  const [authEmail, setAuthEmail] = useState('');
  const [authPassword, setAuthPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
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
  const [kycRefreshKey, setKycRefreshKey] = useState(0);

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    void supabase.auth.getUser().then(({ data }) => {
      setAuthUserId(data.user?.id ?? null);
      setSignedInEmail(data.user?.email ?? null);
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

  async function onSignOut() {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSigningOut(true);
    setAuthMsg(null);
    await supabase.auth.signOut();
    setSigningOut(false);
    setAuthUserId(null);
    setSignedInEmail(null);
    setKycRefreshKey((k) => k + 1);
  }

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
      setAuthMsg({ type: 'err', msg: mapAuthErrorMessage(error.message) });
      return;
    }
    if (data.user?.identities && data.user.identities.length === 0) {
      setAuthMsg({
        type: 'err',
        msg: 'An account with this email may already exist. Please sign in or use account recovery.',
      });
      return;
    }
    if (data.session?.user) {
      setAuthUserId(data.session.user.id);
      setSignedInEmail(data.session.user.email ?? authEmail.trim());
      setKycRefreshKey((k) => k + 1);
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
    setKycRefreshKey((k) => k + 1);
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

        {authUserId ? (
          <div className="mt-4 flex flex-wrap items-center justify-between gap-3 rounded border border-amber-400/35 bg-amber-500/10 p-3.5 text-xs text-amber-100">
            <span>
              You are currently signed in as <strong>{signedInEmail ?? 'an active account'}</strong>.
              Sign out to register a different account.
            </span>
            <button
              type="button"
              onClick={onSignOut}
              disabled={signingOut}
              className="rounded border border-amber-300/40 bg-amber-500/20 px-3 py-1.5 font-semibold text-amber-50 hover:bg-amber-500/30 disabled:opacity-50"
            >
              {signingOut ? 'Signing out...' : 'Sign Out'}
            </button>
          </div>
        ) : (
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
              <div className="relative">
                <input
                  type={showPassword ? 'text' : 'password'}
                  required
                  minLength={8}
                  placeholder="Password (min 8 chars)"
                  value={authPassword}
                  onChange={(e) => setAuthPassword(e.target.value)}
                  className="w-full rounded border border-white/15 bg-plaz-navy-950/70 py-2 pl-3 pr-10 text-white"
                />
                <button
                  type="button"
                  onClick={() => setShowPassword((prev) => !prev)}
                  aria-label={showPassword ? 'Hide password' : 'Show password'}
                  className="absolute right-2 top-1/2 -translate-y-1/2 rounded p-1 text-slate-400 hover:text-white focus:outline-none focus:ring-1 focus:ring-sky-400"
                >
                  {showPassword ? <EyeOff className="h-4 w-4" /> : <Eye className="h-4 w-4" />}
                </button>
              </div>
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

        <div className="mt-4 rounded border border-white/10 bg-plaz-navy-950/40 p-3 text-xs text-slate-300">
          <strong>KYC &amp; Approval Note:</strong> Mandatory KYC document approval requires
          successful malware scanning (<code>clean</code> status) before Admin activation.
        </div>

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

      <PartnerKycPanel refreshKey={kycRefreshKey} />
    </main>
  );
}

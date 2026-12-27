'use client';

import { useEffect, useState, type FormEvent } from 'react';
import Link from 'next/link';
import { Eye, EyeOff } from 'lucide-react';
import { maskPan, sellerOnboardingSchema } from '@plaz/validation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

const SELLER_AGREEMENT_VERSION = '2026-v1';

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

export default function SellerRegisterPage() {
  const [authUserId, setAuthUserId] = useState<string | null>(null);
  const [signedInEmail, setSignedInEmail] = useState<string | null>(null);
  const [signingOut, setSigningOut] = useState(false);
  const [authEmail, setAuthEmail] = useState('');
  const [authPassword, setAuthPassword] = useState('');
  const [showPassword, setShowPassword] = useState(false);
  const [authBusy, setAuthBusy] = useState(false);
  const [authMsg, setAuthMsg] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);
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
  const [busy, setBusy] = useState(false);
  const [status, setStatus] = useState<{ type: 'ok' | 'err'; msg: string } | null>(null);

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    void supabase.auth.getUser().then(({ data }) => {
      setAuthUserId(data.user?.id ?? null);
      setSignedInEmail(data.user?.email ?? null);
      if (data.user?.email) {
        setForm((prev) => ({ ...prev, email: prev.email || data.user?.email || '' }));
      }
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
    setForm((prev) => ({ ...prev, email: '' }));
  }

  async function onSignUp(e: FormEvent) {
    e.preventDefault();
    setAuthMsg(null);
    if (!isSupabaseConfigured()) {
      setAuthMsg({ type: 'err', msg: 'Supabase Cloud is not configured in apps/seller/.env.local.' });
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
      setForm((prev) => ({ ...prev, email: prev.email || authEmail.trim() }));
      setAuthMsg({ type: 'ok', msg: 'Account created and signed in. Complete your business profile below.' });
    } else {
      setAuthMsg({
        type: 'ok',
        msg: 'Account created. Please verify your email address, then sign in to submit your seller application.',
      });
    }
  }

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
      setStatus({
        type: 'err',
        msg: 'Create an account above (or sign in) and verify your email before submitting your seller application.',
      });
      return;
    }
    const maskedPan = maskPan(parsed.data.pan);

    setBusy(true);
    const { data: rpcRes, error } = await supabase.rpc('register_seller_application', {
      p_business_name: parsed.data.businessName,
      p_legal_entity_name: parsed.data.legalEntityName ?? null,
      p_legal_entity_type: parsed.data.legalEntityType ?? null,
      p_business_email: parsed.data.email,
      p_business_phone: parsed.data.phone,
      p_address_line_1: parsed.data.addressLine1 ?? parsed.data.city,
      p_city: parsed.data.city,
      p_state: parsed.data.state,
      p_postal_code: parsed.data.postalCode,
      p_pickup_address_line_1: form.separatePickup
        ? parsed.data.pickupAddressLine1 ?? null
        : parsed.data.addressLine1 ?? null,
      p_pickup_city: form.separatePickup ? parsed.data.pickupCity ?? null : parsed.data.city,
      p_pickup_state: form.separatePickup ? parsed.data.pickupState ?? null : parsed.data.state,
      p_pickup_postal_code: form.separatePickup
        ? parsed.data.pickupPostalCode ?? null
        : parsed.data.postalCode,
      p_pan_masked: maskedPan,
      p_fssai_license_number: parsed.data.fssaiLicenseNumber ?? null,
      p_gstin: parsed.data.gstin ?? null,
      p_payout_account_last4: parsed.data.payoutAccountLast4 ?? null,
      p_payout_ifsc: parsed.data.payoutIfsc ?? null,
      p_agreement_version: SELLER_AGREEMENT_VERSION,
    });
    setBusy(false);
    if (error) {
      setStatus({ type: 'err', msg: error.message });
    } else {
      const slug = (rpcRes as { slug?: string } | null)?.slug ?? '';
      setStatus({
        type: 'ok',
        msg: `Seller application submitted${slug ? ` (${slug})` : ''} with status PENDING. Next step: sign in to upload mandatory KYC documents under /seller/kyc for admin review.`,
      });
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

        {authUserId ? (
          <div className="mt-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-amber-400/35 bg-amber-500/10 p-3.5 text-xs text-amber-100">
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
          <form onSubmit={onSignUp} className="mt-5 space-y-3 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs">
            <div className="font-semibold text-white">Step 1: Create Seller Account</div>
            <p className="text-slate-400">
              Already have an account?{' '}
              <Link href="/login" className="text-emerald-300 underline">
                Sign in here
              </Link>
              .
            </p>
            {authMsg && (
              <div
                className={`rounded border p-2.5 ${
                  authMsg.type === 'ok'
                    ? 'border-emerald-400/35 bg-emerald-500/15 text-emerald-100'
                    : 'border-red-400/35 bg-red-500/15 text-red-100'
                }`}
              >
                {authMsg.msg}
              </div>
            )}
            <div className="grid gap-3 sm:grid-cols-2">
              <input
                type="email"
                required
                placeholder="Account email"
                value={authEmail}
                onChange={(e) => setAuthEmail(e.target.value)}
                className="rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
              <div className="relative">
                <input
                  type={showPassword ? 'text' : 'password'}
                  required
                  minLength={8}
                  placeholder="Password (min 8 chars)"
                  value={authPassword}
                  onChange={(e) => setAuthPassword(e.target.value)}
                  className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 py-2 pl-3 pr-10 text-sm text-white"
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
              className="rounded-lg bg-sky-600 px-4 py-2 font-semibold text-white hover:bg-sky-500 disabled:opacity-50"
            >
              {authBusy ? 'Creating account...' : 'Create Account'}
            </button>
          </form>
        )}

        <div className="mt-4 rounded-lg border border-white/10 bg-plaz-navy-950/40 p-3 text-xs text-slate-300">
          <strong>KYC &amp; Approval Note:</strong> Fields marked <strong>*</strong> are required to
          submit your application. Document approval requires successful malware scanning
          (<code>clean</code> status) before compliance review.
        </div>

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
            <input required placeholder="Bengaluru" value={form.city} onChange={(e) => setForm((p) => ({ ...p, city: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">State *</span>
            <input required placeholder="Karnataka" value={form.state} onChange={(e) => setForm((p) => ({ ...p, state: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">6-digit Business PIN *</span>
            <input required maxLength={6} placeholder="560038" value={form.postalCode} onChange={(e) => setForm((p) => ({ ...p, postalCode: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">PAN (stored masked)</span>
            <input maxLength={10} placeholder="ABCDE1234F" value={form.pan} onChange={(e) => setForm((p) => ({ ...p, pan: e.target.value.toUpperCase() }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">FSSAI License (14 digits)</span>
            <input maxLength={14} placeholder="14-digit FSSAI number" value={form.fssaiLicenseNumber} onChange={(e) => setForm((p) => ({ ...p, fssaiLicenseNumber: e.target.value }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
          </label>
          <label className="block text-xs text-slate-300">
            <span className="mb-1 block">GSTIN (15 chars, optional)</span>
            <input maxLength={15} placeholder="29ABCDE1234F1Z5" value={form.gstin} onChange={(e) => setForm((p) => ({ ...p, gstin: e.target.value.toUpperCase() }))} className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white" />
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
              required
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
              disabled={busy}
              className="w-full rounded-lg bg-emerald-600 py-2.5 text-sm font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
            >
              {busy ? 'Submitting...' : 'Validate & Submit Seller Application'}
            </button>
          </div>
        </form>
      </div>
    </main>
  );
}

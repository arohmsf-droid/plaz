'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { Building2, MapPin, Pencil, Phone, RefreshCw, ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  updateSellerOwnProfile,
} from '@plaz/api';

interface SellerProfileRow {
  business_name: string;
  slug: string;
  status: string;
  lifecycle_status: string;
  business_phone: string;
  business_email: string;
  address_line_1: string;
  city: string;
  state: string;
  postal_code: string;
  gstin: string | null;
  fssai_license_number: string | null;
  payout_account_last4: string | null;
  payout_ifsc: string | null;
  payout_verified: boolean;
  review_note: string | null;
}

function maskTail(value: string | null, visibleTail = 4): string {
  if (!value) return 'Not provided';
  const trimmed = value.trim();
  if (trimmed.length <= visibleTail) return '••••';
  return `${'•'.repeat(Math.min(8, trimmed.length - visibleTail))}${trimmed.slice(-visibleTail)}`;
}

function statusBadgeClass(status: string): string {
  if (status === 'active' || status === 'approved') {
    return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  }
  if (status === 'rejected' || status === 'suspended') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function SellerProfileCard() {
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [editing, setEditing] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);
  const [profile, setProfile] = useState<SellerProfileRow | null>(null);
  const [configured, setConfigured] = useState(true);
  const [draft, setDraft] = useState({
    businessPhone: '',
    businessEmail: '',
    addressLine1: '',
    city: '',
    state: '',
    postalCode: '',
  });

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setConfigured(false);
      setLoading(false);
      return;
    }
    setConfigured(true);
    setLoading(true);
    setError(null);

    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError('Supabase client unavailable.');
      setLoading(false);
      return;
    }

    const { data: userData, error: userErr } = await supabase.auth.getUser();
    if (userErr || !userData.user) {
      setError(userErr?.message ?? 'Sign in required to view your seller profile.');
      setProfile(null);
      setLoading(false);
      return;
    }

    const { data, error: queryErr } = await supabase
      .from('sellers')
      .select(
        'business_name, slug, status, lifecycle_status, business_phone, business_email, address_line_1, city, state, postal_code, gstin, fssai_license_number, payout_account_last4, payout_ifsc, payout_verified, review_note',
      )
      .eq('user_id', userData.user.id)
      .maybeSingle();

    if (queryErr) {
      setError(queryErr.message);
      setProfile(null);
    } else {
      const row = (data as SellerProfileRow | null) ?? null;
      setProfile(row);
      if (row) {
        setDraft({
          businessPhone: row.business_phone,
          businessEmail: row.business_email,
          addressLine1: row.address_line_1,
          city: row.city,
          state: row.state,
          postalCode: row.postal_code,
        });
      }
    }
    setLoading(false);
  }, []);

  async function handleSave(e: FormEvent) {
    e.preventDefault();
    if (saving) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSaving(true);
    setError(null);
    setSuccessMsg(null);
    const res = await updateSellerOwnProfile(supabase, draft);
    setSaving(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    setEditing(false);
    setSuccessMsg('Business contact and address details updated.');
    await load();
  }

  useEffect(() => {
    void load();
  }, [load]);

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Building2 className="h-4 w-4 text-emerald-400" />
          <span>Business Profile</span>
        </div>
        {configured && (
          <div className="flex items-center gap-2">
            {profile && !editing && (
              <button
                type="button"
                onClick={() => {
                  setEditing(true);
                  setError(null);
                  setSuccessMsg(null);
                }}
                className="inline-flex items-center gap-1 rounded border border-emerald-400/30 bg-emerald-500/15 px-2.5 py-1 text-[11px] text-emerald-100 hover:bg-emerald-500/25"
              >
                <Pencil className="h-3 w-3" /> Edit Contact Info
              </button>
            )}
            <button
              type="button"
              onClick={() => void load()}
              disabled={loading || saving}
              className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10 disabled:opacity-50"
            >
              <RefreshCw className="h-3 w-3" /> Refresh
            </button>
          </div>
        )}
      </div>

      {profile?.review_note && (
        <div className="rounded border border-amber-400/30 bg-amber-500/10 p-3 text-amber-100">
          <strong>Account review note:</strong> {profile.review_note}
        </div>
      )}

      {successMsg && (
        <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-3 text-emerald-100">
          {successMsg}
        </div>
      )}

      {editing && profile && (
        <form onSubmit={(e) => void handleSave(e)} className="grid gap-3 rounded border border-white/10 bg-plaz-navy-950/60 p-4 sm:grid-cols-2">
          <div className="text-[11px] text-slate-400 sm:col-span-2">
            Only contact and business address fields are editable. KYC, regulatory IDs, payout details, and storefront slug remain read-only.
          </div>
          <input
            required
            type="email"
            placeholder="Business Email"
            value={draft.businessEmail}
            onChange={(e) => setDraft((d) => ({ ...d, businessEmail: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
          />
          <input
            required
            placeholder="Business Phone"
            value={draft.businessPhone}
            onChange={(e) => setDraft((d) => ({ ...d, businessPhone: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
          />
          <input
            required
            placeholder="Address Line 1"
            value={draft.addressLine1}
            onChange={(e) => setDraft((d) => ({ ...d, addressLine1: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white sm:col-span-2"
          />
          <input
            required
            placeholder="City"
            value={draft.city}
            onChange={(e) => setDraft((d) => ({ ...d, city: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
          />
          <input
            required
            placeholder="State"
            value={draft.state}
            onChange={(e) => setDraft((d) => ({ ...d, state: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
          />
          <input
            required
            placeholder="6-digit PIN"
            value={draft.postalCode}
            onChange={(e) => setDraft((d) => ({ ...d, postalCode: e.target.value }))}
            className="rounded border border-white/15 bg-plaz-navy-950/80 px-3 py-2 text-white"
          />
          <div className="flex items-center justify-end gap-2 sm:col-span-2">
            <button
              type="button"
              onClick={() => setEditing(false)}
              className="rounded border border-white/15 bg-white/5 px-3 py-1.5 text-slate-200 hover:bg-white/10"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={saving}
              className="rounded bg-emerald-600 px-3 py-1.5 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
            >
              {saving ? 'Saving...' : 'Save Changes'}
            </button>
          </div>
        </form>
      )}

      {!configured ? (
        <div className="text-slate-400">Connect Supabase Cloud to view your seller profile.</div>
      ) : loading ? (
        <div className="text-slate-400">Loading business profile...</div>
      ) : error ? (
        <div className="rounded border border-rose-400/30 bg-rose-500/10 p-3 text-rose-100">
          {error}
        </div>
      ) : !profile ? (
        <div className="rounded border border-amber-400/30 bg-amber-500/10 p-3 text-amber-100">
          No seller business profile is linked to this account yet.
        </div>
      ) : (
        <div className="space-y-4">
          <div className="flex flex-wrap items-center gap-2">
            <span
              className={`rounded-full border px-2.5 py-0.5 text-[11px] font-medium capitalize ${statusBadgeClass(profile.status)}`}
            >
              Verification: {profile.status.replaceAll('_', ' ')}
            </span>
            <span
              className={`rounded-full border px-2.5 py-0.5 text-[11px] font-medium capitalize ${statusBadgeClass(profile.lifecycle_status)}`}
            >
              Lifecycle: {profile.lifecycle_status.replaceAll('_', ' ')}
            </span>
            <span
              className={`inline-flex items-center gap-1 rounded-full border px-2.5 py-0.5 text-[11px] font-medium ${
                profile.payout_verified
                  ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200'
                  : 'border-slate-400/30 bg-slate-500/15 text-slate-200'
              }`}
            >
              <ShieldCheck className="h-3 w-3" />
              Payout Verified: {profile.payout_verified ? 'Yes' : 'No'}
            </span>
          </div>

          <div className="grid gap-3 sm:grid-cols-2">
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Business Name</div>
              <div className="mt-0.5 font-medium text-white">{profile.business_name}</div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Storefront Slug</div>
              <code className="mt-0.5 block text-emerald-200">{profile.slug}</code>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="flex items-center gap-1 text-[11px] text-slate-400">
                <Phone className="h-3 w-3" /> Contact Details
              </div>
              <div className="mt-0.5 text-white">{profile.business_email}</div>
              <div className="text-slate-300">{profile.business_phone}</div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="flex items-center gap-1 text-[11px] text-slate-400">
                <MapPin className="h-3 w-3" /> Business Address
              </div>
              <div className="mt-0.5 text-white">{profile.address_line_1}</div>
              <div className="text-slate-300">
                {profile.city}, {profile.state} {profile.postal_code}
              </div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Regulatory Identifiers (Masked)</div>
              <div className="mt-0.5 text-slate-200">
                GSTIN: <code className="text-sky-200">{maskTail(profile.gstin)}</code>
              </div>
              <div className="text-slate-200">
                FSSAI: <code className="text-sky-200">{maskTail(profile.fssai_license_number)}</code>
              </div>
            </div>
            <div className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
              <div className="text-[11px] text-slate-400">Payout Reference (Masked)</div>
              <div className="mt-0.5 text-slate-200">
                Account:{' '}
                <code className="text-sky-200">
                  {profile.payout_account_last4 ? `••••${profile.payout_account_last4}` : 'Not provided'}
                </code>
              </div>
              <div className="text-slate-200">
                IFSC: <code className="text-sky-200">{maskTail(profile.payout_ifsc)}</code>
              </div>
            </div>
          </div>
        </div>
      )}
    </div>
  );
}

'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import {
  Briefcase,
  CheckCircle2,
  Home,
  MapPin,
  Pencil,
  Plus,
  RefreshCw,
  Star,
  Trash2,
} from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

type AddressLabel = 'Home' | 'Work' | 'Other';

interface CustomerAddressRow {
  id: string;
  customer_id: string;
  label: string;
  recipient_name: string;
  recipient_phone: string;
  address_line_1: string;
  address_line_2: string | null;
  landmark: string | null;
  city: string;
  state: string;
  postal_code: string;
  country_code: string;
  location: unknown;
  is_default: boolean;
  created_at: string;
  updated_at: string;
}

interface FormState {
  label: AddressLabel;
  recipientName: string;
  recipientPhone: string;
  addressLine1: string;
  addressLine2: string;
  landmark: string;
  city: string;
  state: string;
  postalCode: string;
  latitude: string;
  longitude: string;
  isDefault: boolean;
}

const EMPTY_FORM: FormState = {
  label: 'Home',
  recipientName: '',
  recipientPhone: '',
  addressLine1: '',
  addressLine2: '',
  landmark: '',
  city: '',
  state: '',
  postalCode: '',
  latitude: '',
  longitude: '',
  isDefault: false,
};

function parseLabel(raw: string): AddressLabel {
  if (raw === 'Work' || raw === 'Other') return raw;
  return 'Home';
}

function LabelIcon({ label }: { label: string }) {
  if (label === 'Work') return <Briefcase className="h-3.5 w-3.5 text-sky-300" />;
  if (label === 'Other') return <MapPin className="h-3.5 w-3.5 text-amber-300" />;
  return <Home className="h-3.5 w-3.5 text-emerald-300" />;
}

export function CustomerAddressesManager() {
  const [configured, setConfigured] = useState(true);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [customerId, setCustomerId] = useState<string | null>(null);
  const [addresses, setAddresses] = useState<CustomerAddressRow[]>([]);
  const [showForm, setShowForm] = useState(false);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [confirmDeleteId, setConfirmDeleteId] = useState<string | null>(null);
  const [form, setForm] = useState<FormState>(EMPTY_FORM);
  const [error, setError] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

  const loadAddresses = useCallback(async () => {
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
      setError('Please sign in to manage your delivery addresses.');
      setCustomerId(null);
      setAddresses([]);
      setLoading(false);
      return;
    }

    const { data: cust, error: custErr } = await supabase
      .from('customers')
      .select('id')
      .eq('user_id', userData.user.id)
      .maybeSingle();

    if (custErr) {
      setError(custErr.message);
      setLoading(false);
      return;
    }

    if (!cust?.id) {
      setError('No customer profile found for this account.');
      setCustomerId(null);
      setAddresses([]);
      setLoading(false);
      return;
    }

    setCustomerId(cust.id);

    const { data, error: addrErr } = await supabase
      .from('customer_addresses')
      .select(
        'id, customer_id, label, recipient_name, recipient_phone, address_line_1, address_line_2, landmark, city, state, postal_code, country_code, location, is_default, created_at, updated_at',
      )
      .eq('customer_id', cust.id)
      .order('is_default', { ascending: false })
      .order('created_at', { ascending: false });

    if (addrErr) {
      setError(addrErr.message);
      setAddresses([]);
    } else {
      setAddresses((data as CustomerAddressRow[]) ?? []);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void loadAddresses();
  }, [loadAddresses]);

  function openAddForm() {
    setEditingId(null);
    setForm({ ...EMPTY_FORM, isDefault: addresses.length === 0 });
    setShowForm(true);
    setError(null);
    setSuccessMsg(null);
  }

  function openEditForm(addr: CustomerAddressRow) {
    setEditingId(addr.id);
    setForm({
      label: parseLabel(addr.label),
      recipientName: addr.recipient_name,
      recipientPhone: addr.recipient_phone,
      addressLine1: addr.address_line_1,
      addressLine2: addr.address_line_2 ?? '',
      landmark: addr.landmark ?? '',
      city: addr.city,
      state: addr.state,
      postalCode: addr.postal_code,
      latitude: '',
      longitude: '',
      isDefault: addr.is_default,
    });
    setShowForm(true);
    setError(null);
    setSuccessMsg(null);
  }

  function cancelForm() {
    setShowForm(false);
    setEditingId(null);
    setForm(EMPTY_FORM);
    setError(null);
  }

  function validateForm(): { ok: true; locationEwkt: string | null } | { ok: false; msg: string } {
    if (!form.recipientName.trim()) return { ok: false, msg: 'Recipient name is required.' };
    if (!form.recipientPhone.trim() || form.recipientPhone.trim().length < 7) {
      return { ok: false, msg: 'A valid recipient phone number is required.' };
    }
    if (!form.addressLine1.trim()) return { ok: false, msg: 'Address line 1 is required.' };
    if (!form.city.trim()) return { ok: false, msg: 'City is required.' };
    if (!form.state.trim()) return { ok: false, msg: 'State is required.' };
    if (!/^\d{6}$/.test(form.postalCode.trim())) {
      return { ok: false, msg: 'Enter a valid 6-digit Indian PIN code.' };
    }

    const latRaw = form.latitude.trim();
    const lngRaw = form.longitude.trim();
    if (latRaw || lngRaw) {
      if (!latRaw || !lngRaw) {
        return { ok: false, msg: 'Provide both latitude and longitude, or leave both blank.' };
      }
      const lat = Number(latRaw);
      const lng = Number(lngRaw);
      if (!Number.isFinite(lat) || lat < -90 || lat > 90) {
        return { ok: false, msg: 'Latitude must be a number between -90 and 90.' };
      }
      if (!Number.isFinite(lng) || lng < -180 || lng > 180) {
        return { ok: false, msg: 'Longitude must be a number between -180 and 180.' };
      }
      return { ok: true, locationEwkt: `SRID=4326;POINT(${lng} ${lat})` };
    }
    return { ok: true, locationEwkt: null };
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (saving) return;
    setError(null);
    setSuccessMsg(null);

    const validation = validateForm();
    if (!validation.ok) {
      setError(validation.msg);
      return;
    }

    if (!customerId) {
      setError('Authenticated customer profile is unavailable.');
      return;
    }

    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError('Supabase client unavailable.');
      return;
    }

    setSaving(true);

    const basePayload: Record<string, unknown> = {
      label: form.label,
      recipient_name: form.recipientName.trim(),
      recipient_phone: form.recipientPhone.trim(),
      address_line_1: form.addressLine1.trim(),
      address_line_2: form.addressLine2.trim() || null,
      landmark: form.landmark.trim() || null,
      city: form.city.trim(),
      state: form.state.trim(),
      postal_code: form.postalCode.trim(),
      country_code: 'IN',
    };
    if (validation.locationEwkt) {
      basePayload.location = validation.locationEwkt;
    }

    let targetAddressId: string | null = editingId;

    if (editingId) {
      // Edit path: update ordinary fields only (never clear another default from the browser)
      const { error: updErr } = await supabase
        .from('customer_addresses')
        .update(basePayload)
        .eq('id', editingId)
        .eq('customer_id', customerId);
      if (updErr) {
        setError(updErr.message);
        setSaving(false);
        return;
      }
    } else {
      // Add path: always insert with is_default = false; promote atomically via RPC if requested
      const { data: inserted, error: insErr } = await supabase
        .from('customer_addresses')
        .insert({ ...basePayload, customer_id: customerId, is_default: false })
        .select('id')
        .single();
      if (insErr || !inserted?.id) {
        setError(insErr?.message ?? 'Address could not be saved.');
        setSaving(false);
        return;
      }
      targetAddressId = inserted.id;
    }

    if (form.isDefault && targetAddressId) {
      const { error: rpcErr } = await supabase.rpc('set_default_customer_address', {
        p_address_id: targetAddressId,
      });
      if (rpcErr) {
        setSaving(false);
        setShowForm(false);
        setEditingId(null);
        setForm(EMPTY_FORM);
        await loadAddresses();
        setError(
          editingId
            ? `Address details were saved, but setting it as default failed (${rpcErr.message}). Your previous default was preserved — click "Set Default" on that address to retry.`
            : `Address was saved, but could not be set as default (${rpcErr.message}). Your previous default was preserved — click "Set Default" on that address to retry.`,
        );
        return;
      }
    }

    setSuccessMsg(
      editingId
        ? form.isDefault
          ? 'Address updated and set as default.'
          : 'Address updated successfully.'
        : form.isDefault
          ? 'Address saved and set as default.'
          : 'Address saved successfully.',
    );
    setSaving(false);
    setShowForm(false);
    setEditingId(null);
    setForm(EMPTY_FORM);
    await loadAddresses();
  }

  async function handleSetDefault(addrId: string) {
    if (!customerId || saving) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;

    setSaving(true);
    setError(null);
    setSuccessMsg(null);

    const { error: rpcErr } = await supabase.rpc('set_default_customer_address', {
      p_address_id: addrId,
    });

    if (rpcErr) {
      setError(`Could not update default address: ${rpcErr.message}`);
      setSaving(false);
      return;
    }

    setSuccessMsg('Default delivery address updated.');
    setSaving(false);
    await loadAddresses();
  }

  async function handleDelete(addrId: string) {
    if (!customerId) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;

    setSaving(true);
    setError(null);
    setSuccessMsg(null);

    const { error: delErr } = await supabase
      .from('customer_addresses')
      .delete()
      .eq('id', addrId)
      .eq('customer_id', customerId);

    if (delErr) {
      setError(delErr.message);
      setSaving(false);
      return;
    }

    setConfirmDeleteId(null);
    setSuccessMsg('Address deleted.');
    setSaving(false);
    await loadAddresses();
  }

  return (
    <div className="space-y-5">
      <div className="plaz-panel flex flex-wrap items-center justify-between gap-3 p-6">
        <div>
          <h1 className="text-xl font-semibold text-white">Delivery Addresses</h1>
          <p className="mt-1 text-xs text-slate-400">
            Manage your saved Indian delivery addresses (6-digit PIN code validation, RLS-scoped to
            your customer account).
          </p>
        </div>
        <div className="flex items-center gap-2">
          {configured && (
            <button
              type="button"
              onClick={() => void loadAddresses()}
              disabled={loading || saving}
              className="inline-flex items-center gap-1.5 rounded-lg border border-white/15 bg-white/5 px-3 py-2 text-xs font-medium text-slate-200 hover:bg-white/10 disabled:opacity-50"
            >
              <RefreshCw className="h-3.5 w-3.5" />
              Refresh
            </button>
          )}
          {configured && customerId && (
            <button
              type="button"
              onClick={openAddForm}
              disabled={saving}
              className="inline-flex items-center gap-1.5 rounded-lg bg-blue-600 px-3 py-2 text-xs font-semibold text-white hover:bg-blue-500 disabled:opacity-50"
            >
              <Plus className="h-3.5 w-3.5" />
              Add Address
            </button>
          )}
        </div>
      </div>

      <div className="rounded-lg border border-sky-400/20 bg-sky-500/10 px-4 py-3 text-xs text-sky-100">
        <strong>Serviceability note:</strong> Delivery availability and hub distance checks are not
        yet active on this Staging environment (no PostGIS serviceability RPC or active collection
        hubs configured yet). Saving an address works independently of serviceability.
      </div>

      {error && (
        <div className="rounded-lg border border-rose-400/30 bg-rose-500/10 px-4 py-3 text-xs text-rose-100">
          {error}
        </div>
      )}
      {successMsg && (
        <div className="flex items-center gap-2 rounded-lg border border-emerald-400/30 bg-emerald-500/10 px-4 py-3 text-xs text-emerald-100">
          <CheckCircle2 className="h-4 w-4 shrink-0 text-emerald-300" />
          <span>{successMsg}</span>
        </div>
      )}

      {showForm && (
        <form onSubmit={(e) => void handleSubmit(e)} className="plaz-panel space-y-4 p-6 text-xs">
          <h2 className="text-sm font-semibold text-white">
            {editingId ? 'Edit Address' : 'Add New Address'}
          </h2>

          <div className="flex flex-wrap gap-2">
            {(['Home', 'Work', 'Other'] as const).map((lbl) => (
              <button
                key={lbl}
                type="button"
                onClick={() => setForm((f) => ({ ...f, label: lbl }))}
                className={`inline-flex items-center gap-1.5 rounded-lg border px-3 py-1.5 text-xs font-medium ${
                  form.label === lbl
                    ? 'border-blue-400/50 bg-blue-500/20 text-white'
                    : 'border-white/15 bg-white/5 text-slate-300 hover:bg-white/10'
                }`}
              >
                <LabelIcon label={lbl} />
                {lbl}
              </button>
            ))}
          </div>

          <div className="grid gap-3 sm:grid-cols-2">
            <label className="block text-slate-300">
              <span className="mb-1 block">Recipient Name *</span>
              <input
                required
                value={form.recipientName}
                onChange={(e) => setForm((f) => ({ ...f, recipientName: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Recipient Phone *</span>
              <input
                required
                value={form.recipientPhone}
                onChange={(e) => setForm((f) => ({ ...f, recipientPhone: e.target.value }))}
                placeholder="+919876543210"
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300 sm:col-span-2">
              <span className="mb-1 block">Address Line 1 *</span>
              <input
                required
                value={form.addressLine1}
                onChange={(e) => setForm((f) => ({ ...f, addressLine1: e.target.value }))}
                placeholder="House / Flat No., Building, Street"
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Address Line 2 (Locality / Area)</span>
              <input
                value={form.addressLine2}
                onChange={(e) => setForm((f) => ({ ...f, addressLine2: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Landmark (optional)</span>
              <input
                value={form.landmark}
                onChange={(e) => setForm((f) => ({ ...f, landmark: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">City *</span>
              <input
                required
                value={form.city}
                onChange={(e) => setForm((f) => ({ ...f, city: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">State *</span>
              <input
                required
                value={form.state}
                onChange={(e) => setForm((f) => ({ ...f, state: e.target.value }))}
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">6-Digit Indian PIN Code *</span>
              <input
                required
                inputMode="numeric"
                maxLength={6}
                pattern="\d{6}"
                value={form.postalCode}
                onChange={(e) =>
                  setForm((f) => ({ ...f, postalCode: e.target.value.replace(/\D/g, '').slice(0, 6) }))
                }
                placeholder="560001"
                className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <div className="grid grid-cols-2 gap-2">
              <label className="block text-slate-300">
                <span className="mb-1 block">Latitude (optional)</span>
                <input
                  value={form.latitude}
                  onChange={(e) => setForm((f) => ({ ...f, latitude: e.target.value }))}
                  placeholder="12.9716"
                  className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
                />
              </label>
              <label className="block text-slate-300">
                <span className="mb-1 block">Longitude (optional)</span>
                <input
                  value={form.longitude}
                  onChange={(e) => setForm((f) => ({ ...f, longitude: e.target.value }))}
                  placeholder="77.5946"
                  className="w-full rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
                />
              </label>
            </div>
          </div>

          <label className="flex cursor-pointer items-center gap-2 text-slate-200">
            <input
              type="checkbox"
              checked={form.isDefault}
              onChange={(e) => setForm((f) => ({ ...f, isDefault: e.target.checked }))}
              className="h-4 w-4"
            />
            <span>Set as default delivery address</span>
          </label>

          <div className="flex flex-wrap justify-end gap-2 pt-2">
            <button
              type="button"
              onClick={cancelForm}
              disabled={saving}
              className="rounded-lg border border-white/15 bg-white/5 px-4 py-2 text-xs font-medium text-slate-200 hover:bg-white/10 disabled:opacity-50"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={saving}
              className="rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-500 disabled:opacity-50"
            >
              {saving ? 'Saving...' : editingId ? 'Update Address' : 'Save Address'}
            </button>
          </div>
        </form>
      )}

      {!configured ? (
        <div className="plaz-panel p-6 text-xs text-slate-400">
          Connect Supabase Cloud to manage delivery addresses.
        </div>
      ) : loading ? (
        <div className="plaz-panel p-6 text-xs text-slate-400">Loading saved addresses...</div>
      ) : addresses.length === 0 ? (
        <div className="plaz-panel space-y-2 p-6 text-xs text-slate-300">
          <div className="font-medium text-white">No saved addresses yet</div>
          <p className="text-slate-400">
            Add your Home, Work, or Other delivery address to use it during checkout.
          </p>
        </div>
      ) : (
        <div className="grid gap-4 md:grid-cols-2">
          {addresses.map((addr) => (
            <div
              key={addr.id}
              className={`plaz-panel flex flex-col justify-between gap-4 p-5 text-xs ${
                addr.is_default ? 'border-emerald-400/40' : ''
              }`}
            >
              <div className="space-y-1.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div className="inline-flex items-center gap-1.5 font-semibold text-white">
                    <LabelIcon label={addr.label} />
                    <span>{addr.label}</span>
                  </div>
                  {addr.is_default && (
                    <span className="inline-flex items-center gap-1 rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2 py-0.5 text-[10px] font-medium text-emerald-200">
                      <Star className="h-3 w-3" /> Default
                    </span>
                  )}
                </div>
                <div className="font-medium text-slate-100">{addr.recipient_name}</div>
                <div className="text-slate-300">{addr.address_line_1}</div>
                {addr.address_line_2 && <div className="text-slate-300">{addr.address_line_2}</div>}
                {addr.landmark && (
                  <div className="text-slate-400">Landmark: {addr.landmark}</div>
                )}
                <div className="text-slate-200">
                  {addr.city}, {addr.state} — <code className="text-sky-200">{addr.postal_code}</code>
                </div>
                <div className="text-slate-400">Phone: {addr.recipient_phone}</div>
                {addr.location != null && (
                  <div className="text-[11px] text-emerald-300/90">GPS coordinates saved</div>
                )}
              </div>

              <div className="flex flex-wrap items-center justify-between gap-2 border-t border-white/10 pt-3">
                <div className="flex items-center gap-2">
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() => openEditForm(addr)}
                    className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10 disabled:opacity-50"
                  >
                    <Pencil className="h-3 w-3" /> Edit
                  </button>
                  {!addr.is_default && (
                    <button
                      type="button"
                      disabled={saving}
                      onClick={() => void handleSetDefault(addr.id)}
                      className="inline-flex items-center gap-1 rounded border border-emerald-400/25 bg-emerald-500/10 px-2.5 py-1 text-[11px] text-emerald-200 hover:bg-emerald-500/20 disabled:opacity-50"
                    >
                      <Star className="h-3 w-3" /> Set Default
                    </button>
                  )}
                </div>

                {confirmDeleteId === addr.id ? (
                  <div className="flex items-center gap-1.5">
                    <button
                      type="button"
                      disabled={saving}
                      onClick={() => void handleDelete(addr.id)}
                      className="rounded border border-rose-400/40 bg-rose-500/20 px-2.5 py-1 text-[11px] font-medium text-rose-100 hover:bg-rose-500/30 disabled:opacity-50"
                    >
                      Confirm Delete
                    </button>
                    <button
                      type="button"
                      disabled={saving}
                      onClick={() => setConfirmDeleteId(null)}
                      className="rounded border border-white/15 bg-white/5 px-2 py-1 text-[11px] text-slate-300 hover:bg-white/10"
                    >
                      Cancel
                    </button>
                  </div>
                ) : (
                  <button
                    type="button"
                    disabled={saving}
                    onClick={() => setConfirmDeleteId(addr.id)}
                    className="inline-flex items-center gap-1 rounded border border-rose-400/20 bg-rose-500/10 px-2.5 py-1 text-[11px] text-rose-200 hover:bg-rose-500/20 disabled:opacity-50"
                  >
                    <Trash2 className="h-3 w-3" /> Delete
                  </button>
                )}
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

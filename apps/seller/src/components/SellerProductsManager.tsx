'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { CheckCircle2, ImagePlus, PackagePlus, Pencil, Power, RefreshCw, ShieldAlert } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  createSellerProduct,
  fetchPublicCategories,
  fetchSellerOwnProducts,
  isSupabaseConfigured,
  setSellerProductActive,
  updateSellerProduct,
  type SellerProductInput,
  type SellerProductRow,
} from '@plaz/api';
import { MediaUploader } from './MediaUploader';

interface CategoryOption {
  id: string;
  name: string;
  slug: string;
  requires_cold_chain: boolean;
  requires_fssai: boolean;
}

const EMPTY_FORM = {
  categoryId: '',
  sku: '',
  name: '',
  shortDescription: '',
  description: '',
  unitLabel: 'kg',
  netWeightKg: '1',
  basePriceInr: '100',
  mrpInr: '',
  taxRatePercent: '0',
  shelfLifeDays: '',
  originRegion: '',
  ingredients: '',
  allergens: '',
  storageInstructions: '',
  requiresColdChain: false,
  isSubscriptionEligible: false,
  isPreorderEligible: false,
  isBatchOrderEligible: false,
};

function badgeClass(status: string): string {
  if (status === 'approved' || status === 'published') {
    return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  }
  if (status === 'rejected' || status === 'delisted') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function SellerProductsManager() {
  const [configured, setConfigured] = useState(true);
  const [loading, setLoading] = useState(true);
  const [saving, setSaving] = useState(false);
  const [categories, setCategories] = useState<CategoryOption[]>([]);
  const [products, setProducts] = useState<SellerProductRow[]>([]);
  const [showForm, setShowForm] = useState(false);
  const [editingId, setEditingId] = useState<string | null>(null);
  const [editingApproved, setEditingApproved] = useState(false);
  const [imageProductId, setImageProductId] = useState<string | null>(null);
  const [statusFilter, setStatusFilter] = useState<'all' | 'approved' | 'pending' | 'rejected' | 'paused'>('all');
  const [form, setForm] = useState(EMPTY_FORM);
  const [error, setError] = useState<string | null>(null);
  const [successMsg, setSuccessMsg] = useState<string | null>(null);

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
    const [catRes, prodRes] = await Promise.all([
      fetchPublicCategories(supabase),
      fetchSellerOwnProducts(supabase),
    ]);
    if (catRes.error) setError(catRes.error);
    else setCategories(catRes.data ?? []);
    if (prodRes.error) setError(prodRes.error);
    else setProducts(prodRes.data ?? []);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  function openCreate() {
    setEditingId(null);
    setEditingApproved(false);
    setForm({ ...EMPTY_FORM, categoryId: categories[0]?.id ?? '' });
    setShowForm(true);
    setError(null);
    setSuccessMsg(null);
  }

  function openEdit(p: SellerProductRow) {
    setEditingId(p.id);
    setEditingApproved(p.approval_status === 'approved');
    setForm({
      categoryId: p.category_id,
      sku: p.sku,
      name: p.name,
      shortDescription: p.short_description ?? '',
      description: p.description ?? '',
      unitLabel: p.unit_label,
      netWeightKg: String(p.net_weight_kg),
      basePriceInr: String(p.base_price_inr),
      mrpInr: p.mrp_inr != null ? String(p.mrp_inr) : '',
      taxRatePercent: String(p.tax_rate_percent ?? 0),
      shelfLifeDays: p.shelf_life_days != null ? String(p.shelf_life_days) : '',
      originRegion: p.origin_region ?? '',
      ingredients: p.ingredients ?? '',
      allergens: p.allergens ?? '',
      storageInstructions: p.storage_instructions ?? '',
      requiresColdChain: p.requires_cold_chain,
      isSubscriptionEligible: p.is_subscription_eligible,
      isPreorderEligible: p.is_preorder_eligible,
      isBatchOrderEligible: p.is_batch_order_eligible,
    });
    setShowForm(true);
    setError(null);
    setSuccessMsg(null);
  }

  async function handleSubmit(e: FormEvent) {
    e.preventDefault();
    if (saving) return;
    setError(null);
    setSuccessMsg(null);
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;

    const input: SellerProductInput = {
      categoryId: form.categoryId,
      sku: form.sku,
      name: form.name,
      shortDescription: form.shortDescription,
      description: form.description,
      unitLabel: form.unitLabel,
      netWeightKg: Number(form.netWeightKg),
      basePriceInr: Number(form.basePriceInr),
      mrpInr: form.mrpInr.trim() ? Number(form.mrpInr) : null,
      taxRatePercent: Number(form.taxRatePercent || '0'),
      shelfLifeDays: form.shelfLifeDays.trim() ? Number(form.shelfLifeDays) : null,
      originRegion: form.originRegion,
      ingredients: form.ingredients,
      allergens: form.allergens,
      storageInstructions: form.storageInstructions,
      requiresColdChain: form.requiresColdChain,
      isSubscriptionEligible: form.isSubscriptionEligible,
      isPreorderEligible: form.isPreorderEligible,
      isBatchOrderEligible: form.isBatchOrderEligible,
    };

    setSaving(true);
    const res = editingId
      ? await updateSellerProduct(supabase, editingId, input)
      : await createSellerProduct(supabase, input);
    setSaving(false);

    if (res.error) {
      setError(res.error);
      return;
    }

    setSuccessMsg(
      editingId
        ? editingApproved
          ? 'Product updated. Material edits reset approval_status to pending for Admin re-review.'
          : 'Product updated successfully.'
        : 'Product created as pending/draft. Admin approval is required before customer visibility.',
    );
    setShowForm(false);
    setEditingId(null);
    setForm(EMPTY_FORM);
    await load();
  }

  async function handleToggleActive(p: SellerProductRow) {
    if (saving) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSaving(true);
    setError(null);
    setSuccessMsg(null);
    const res = await setSellerProductActive(supabase, p.id, !p.is_active);
    setSaving(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    setSuccessMsg(res.data?.is_active ? 'Product activated.' : 'Product paused.');
    await load();
  }

  const categoryName = (id: string) => categories.find((c) => c.id === id)?.name ?? 'Category';

  return (
    <div className="space-y-4">
      <div className="plaz-panel flex flex-wrap items-center justify-between gap-2 p-5 text-xs">
        <div>
          <div className="text-sm font-semibold text-white">Your Product Catalog ({products.length})</div>
          <p className="mt-0.5 text-slate-400">
            New products always start as <code className="text-sky-200">pending / draft / inactive</code>.
          </p>
        </div>
        <div className="flex items-center gap-2">
          {configured && (
            <button
              type="button"
              onClick={() => void load()}
              disabled={loading || saving}
              className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1.5 text-slate-200 hover:bg-white/10 disabled:opacity-50"
            >
              <RefreshCw className="h-3.5 w-3.5" /> Refresh
            </button>
          )}
          {configured && (
            <button
              type="button"
              onClick={openCreate}
              disabled={saving || categories.length === 0}
              className="inline-flex items-center gap-1.5 rounded bg-emerald-600 px-3 py-1.5 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
            >
              <PackagePlus className="h-3.5 w-3.5" /> New Product
            </button>
          )}
        </div>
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
        <form onSubmit={(e) => void handleSubmit(e)} className="plaz-panel space-y-4 p-5 text-xs">
          <div className="text-sm font-semibold text-white">
            {editingId ? 'Edit Product' : 'Create Product'}
          </div>
          {editingApproved && (
            <div className="flex items-start gap-2 rounded border border-amber-400/30 bg-amber-500/10 p-3 text-amber-100">
              <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-300" />
              <span>
                Editing name, category, description, weight, cold-chain, ingredients, allergens, or
                origin on an approved product automatically resets it to{' '}
                <strong>pending / under_review</strong> and pauses customer visibility.
              </span>
            </div>
          )}
          <div className="grid gap-3 sm:grid-cols-2">
            <label className="block text-slate-300">
              <span className="mb-1 block">Category *</span>
              <select
                required
                value={form.categoryId}
                onChange={(e) => setForm((f) => ({ ...f, categoryId: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              >
                <option value="">Select category</option>
                {categories.map((c) => (
                  <option key={c.id} value={c.id}>
                    {c.name}
                  </option>
                ))}
              </select>
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">SKU *</span>
              <input
                required
                value={form.sku}
                onChange={(e) => setForm((f) => ({ ...f, sku: e.target.value }))}
                placeholder="FV-TOM-1KG"
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300 sm:col-span-2">
              <span className="mb-1 block">Product Name *</span>
              <input
                required
                value={form.name}
                onChange={(e) => setForm((f) => ({ ...f, name: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Unit Label *</span>
              <input
                required
                value={form.unitLabel}
                onChange={(e) => setForm((f) => ({ ...f, unitLabel: e.target.value }))}
                placeholder="kg / pack / litre"
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Net Weight (kg) *</span>
              <input
                required
                type="number"
                step="0.001"
                min="0.001"
                value={form.netWeightKg}
                onChange={(e) => setForm((f) => ({ ...f, netWeightKg: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Base Price (₹) *</span>
              <input
                required
                type="number"
                step="0.01"
                min="0"
                value={form.basePriceInr}
                onChange={(e) => setForm((f) => ({ ...f, basePriceInr: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">MRP (₹, optional)</span>
              <input
                type="number"
                step="0.01"
                min="0"
                value={form.mrpInr}
                onChange={(e) => setForm((f) => ({ ...f, mrpInr: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">GST Tax Rate (%)</span>
              <input
                type="number"
                step="0.01"
                min="0"
                max="100"
                value={form.taxRatePercent}
                onChange={(e) => setForm((f) => ({ ...f, taxRatePercent: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Shelf Life (days, optional)</span>
              <input
                type="number"
                min="1"
                step="1"
                value={form.shelfLifeDays}
                onChange={(e) => setForm((f) => ({ ...f, shelfLifeDays: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300 sm:col-span-2">
              <span className="mb-1 block">Description</span>
              <textarea
                rows={2}
                value={form.description}
                onChange={(e) => setForm((f) => ({ ...f, description: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Origin Region</span>
              <input
                value={form.originRegion}
                onChange={(e) => setForm((f) => ({ ...f, originRegion: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Storage Instructions</span>
              <input
                value={form.storageInstructions}
                onChange={(e) => setForm((f) => ({ ...f, storageInstructions: e.target.value }))}
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Ingredients (optional)</span>
              <input
                value={form.ingredients}
                onChange={(e) => setForm((f) => ({ ...f, ingredients: e.target.value }))}
                placeholder="e.g. Organic cow milk, salt"
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
            <label className="block text-slate-300">
              <span className="mb-1 block">Allergens (optional)</span>
              <input
                value={form.allergens}
                onChange={(e) => setForm((f) => ({ ...f, allergens: e.target.value }))}
                placeholder="e.g. Milk, tree nuts"
                className="w-full rounded border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-sm text-white"
              />
            </label>
          </div>

          <div className="flex flex-wrap gap-4 text-slate-200">
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={form.requiresColdChain}
                onChange={(e) => setForm((f) => ({ ...f, requiresColdChain: e.target.checked }))}
              />
              Requires cold chain
            </label>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={form.isPreorderEligible}
                onChange={(e) => setForm((f) => ({ ...f, isPreorderEligible: e.target.checked }))}
              />
              Pre-order eligible
            </label>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={form.isBatchOrderEligible}
                onChange={(e) => setForm((f) => ({ ...f, isBatchOrderEligible: e.target.checked }))}
              />
              Batch order eligible
            </label>
            <label className="flex items-center gap-2">
              <input
                type="checkbox"
                checked={form.isSubscriptionEligible}
                onChange={(e) => setForm((f) => ({ ...f, isSubscriptionEligible: e.target.checked }))}
              />
              Subscription eligible
            </label>
          </div>

          <div className="flex justify-end gap-2">
            <button
              type="button"
              onClick={() => setShowForm(false)}
              className="rounded border border-white/15 bg-white/5 px-4 py-2 text-slate-200 hover:bg-white/10"
            >
              Cancel
            </button>
            <button
              type="submit"
              disabled={saving}
              className="rounded bg-emerald-600 px-4 py-2 font-semibold text-white hover:bg-emerald-500 disabled:opacity-50"
            >
              {saving ? 'Saving...' : editingId ? 'Save Changes' : 'Submit Product'}
            </button>
          </div>
        </form>
      )}

      {!configured ? (
        <div className="plaz-panel p-5 text-xs text-slate-400">Connect Supabase Cloud to manage products.</div>
      ) : loading ? (
        <div className="plaz-panel p-5 text-xs text-slate-400">Loading products...</div>
      ) : products.length === 0 ? (
        <div className="plaz-panel p-5 text-xs text-slate-400">
          No products created yet. Click <strong>New Product</strong> to submit your first item for Admin review.
        </div>
      ) : (
        <div className="space-y-3">
          <div className="flex flex-wrap gap-1.5 text-[11px]">
            {(['all', 'approved', 'pending', 'rejected', 'paused'] as const).map((f) => (
              <button
                key={f}
                type="button"
                onClick={() => setStatusFilter(f)}
                className={`rounded-full border px-2.5 py-0.5 capitalize ${
                  statusFilter === f
                    ? 'border-sky-400/40 bg-sky-500/20 text-sky-100'
                    : 'border-white/15 bg-white/5 text-slate-300 hover:bg-white/10'
                }`}
              >
                {f}
              </button>
            ))}
          </div>
          {imageProductId && (
            <div className="space-y-2">
              <div className="flex items-center justify-between text-xs text-slate-300">
                <span>
                  Inline Image Upload for{' '}
                  <strong className="text-white">
                    {products.find((x) => x.id === imageProductId)?.name ?? 'Selected Product'}
                  </strong>
                </span>
                <button
                  type="button"
                  onClick={() => setImageProductId(null)}
                  className="text-sky-300 hover:underline"
                >
                  Close
                </button>
              </div>
              <MediaUploader
                mode="product_staging"
                title="Product Image Upload (Staging & Malware Scan)"
                allowPdf={false}
                initialProductId={imageProductId}
              />
            </div>
          )}
          <div className="grid gap-3 md:grid-cols-2">
          {products
            .filter((p) => {
              if (statusFilter === 'all') return true;
              if (statusFilter === 'paused') return !p.is_active;
              return p.approval_status === statusFilter;
            })
            .map((p) => (
            <div key={p.id} className="plaz-panel space-y-3 p-4 text-xs">
              <div className="flex items-start justify-between gap-2">
                <div>
                  <div className="text-sm font-semibold text-white">{p.name}</div>
                  <div className="text-slate-400">
                    <code className="text-sky-200">{p.sku}</code> · {categoryName(p.category_id)} · {p.net_weight_kg} kg
                  </div>
                </div>
                <div className="text-right font-semibold text-white">
                  ₹{Number(p.base_price_inr).toFixed(2)}
                </div>
              </div>
              <div className="flex flex-wrap gap-1.5">
                <span className={`rounded-full border px-2 py-0.5 text-[10px] ${badgeClass(p.approval_status)}`}>
                  Approval: {p.approval_status}
                </span>
                <span className={`rounded-full border px-2 py-0.5 text-[10px] ${badgeClass(p.lifecycle_status)}`}>
                  Lifecycle: {p.lifecycle_status}
                </span>
                <span className="rounded-full border border-white/15 bg-white/5 px-2 py-0.5 text-[10px] text-slate-200">
                  {p.is_active ? 'Active' : 'Inactive'}
                </span>
                {p.requires_rereview && (
                  <span className="rounded-full border border-amber-400/30 bg-amber-500/15 px-2 py-0.5 text-[10px] text-amber-200">
                    Re-review required
                  </span>
                )}
              </div>
              {p.material_change_note && (
                <div className="rounded border border-amber-400/20 bg-amber-500/10 p-2 text-[11px] text-amber-100">
                  Review note: {p.material_change_note}
                </div>
              )}
              <div className="flex items-center gap-2 border-t border-white/10 pt-2.5">
                <button
                  type="button"
                  disabled={saving}
                  onClick={() => openEdit(p)}
                  className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10"
                >
                  <Pencil className="h-3 w-3" /> Edit
                </button>
                <button
                  type="button"
                  disabled={saving}
                  onClick={() => setImageProductId(p.id)}
                  className="inline-flex items-center gap-1 rounded border border-emerald-400/25 bg-emerald-500/10 px-2.5 py-1 text-[11px] text-emerald-200 hover:bg-emerald-500/20"
                >
                  <ImagePlus className="h-3 w-3" /> Images
                </button>
                <button
                  type="button"
                  disabled={saving || (!p.is_active && p.approval_status !== 'approved')}
                  onClick={() => void handleToggleActive(p)}
                  title={p.approval_status !== 'approved' ? 'Admin approval required before activating' : ''}
                  className="inline-flex items-center gap-1 rounded border border-sky-400/25 bg-sky-500/10 px-2.5 py-1 text-[11px] text-sky-200 hover:bg-sky-500/20 disabled:opacity-40"
                >
                  <Power className="h-3 w-3" /> {p.is_active ? 'Pause' : 'Activate'}
                </button>
              </div>
            </div>
          ))}
          </div>
        </div>
      )}
    </div>
  );
}

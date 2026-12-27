'use client';

import { useCallback, useEffect, useState, type FormEvent } from 'react';
import { Boxes, History, Layers, RefreshCw, Save } from 'lucide-react';
import {
  adjustSellerInventory,
  createBrowserSupabaseClient,
  fetchSellerInventory,
  fetchSellerInventoryMovements,
  fetchSellerOwnProducts,
  fetchSellerProductBatches,
  isSupabaseConfigured,
  upsertSellerProductBatch,
  type InventoryAdjustMode,
  type InventoryMovementRow,
  type ProductBatchRow,
  type SellerInventoryRow,
  type SellerProductRow,
} from '@plaz/api';

export function SellerInventoryManager() {
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState<string | null>(null);
  const [products, setProducts] = useState<SellerProductRow[]>([]);
  const [invByProd, setInvByProd] = useState<Record<string, SellerInventoryRow>>({});
  const [movements, setMovements] = useState<InventoryMovementRow[]>([]);
  const [batches, setBatches] = useState<ProductBatchRow[]>([]);
  const [showMovements, setShowMovements] = useState(false);

  const [modeDraft, setModeDraft] = useState<Record<string, InventoryAdjustMode>>({});
  const [qtyDraft, setQtyDraft] = useState<Record<string, string>>({});
  const [thresholdDraft, setThresholdDraft] = useState<Record<string, string>>({});
  const [reasonDraft, setReasonDraft] = useState<Record<string, string>>({});

  const [batchForm, setBatchForm] = useState({
    productId: '',
    batchCode: '',
    totalQuantity: '10',
    availableQuantity: '10',
    harvestedAt: '',
    expiresAt: '',
    minBatchOrderQty: '',
    preorderClosesAt: '',
  });
  const [batchBusy, setBatchBusy] = useState(false);

  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const [pRes, iRes, mRes, bRes] = await Promise.all([
      fetchSellerOwnProducts(supabase),
      fetchSellerInventory(supabase),
      fetchSellerInventoryMovements(supabase, undefined, 25),
      fetchSellerProductBatches(supabase),
    ]);
    const errors: string[] = [];
    if (pRes.error) errors.push(`Products: ${pRes.error}`);
    if (iRes.error) errors.push(`Inventory: ${iRes.error}`);
    if (mRes.error) errors.push(`Movements: ${mRes.error}`);
    if (bRes.error) errors.push(`Batches: ${bRes.error}`);
    if (errors.length > 0) setError(errors.join(' | '));
    const prods = pRes.data ?? [];
    const invs = iRes.data ?? [];
    const map: Record<string, SellerInventoryRow> = {};
    const qMap: Record<string, string> = {};
    const tMap: Record<string, string> = {};
    const modMap: Record<string, InventoryAdjustMode> = {};
    for (const inv of invs) map[inv.product_id] = inv;
    for (const p of prods) {
      qMap[p.id] = String(map[p.id]?.available_quantity ?? 0);
      tMap[p.id] = String(map[p.id]?.low_stock_threshold ?? 5);
      modMap[p.id] = 'set';
    }
    setProducts(prods);
    setInvByProd(map);
    setQtyDraft(qMap);
    setThresholdDraft(tMap);
    setModeDraft(modMap);
    setMovements(mRes.data ?? []);
    setBatches(bRes.data ?? []);
    setBatchForm((prev) => ({ ...prev, productId: prev.productId || prods[0]?.id || '' }));
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function save(productId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const mode = modeDraft[productId] ?? 'set';
    const rawQty = Number(qtyDraft[productId]);
    const rawThreshold = Number(thresholdDraft[productId] ?? 5);
    if (!Number.isFinite(rawQty) || rawQty < 0 || !Number.isInteger(rawQty)) {
      setError('Quantity must be a non-negative whole number.');
      return;
    }
    if (!Number.isFinite(rawThreshold) || rawThreshold < 0 || !Number.isInteger(rawThreshold)) {
      setError('Low-stock threshold must be a non-negative whole number.');
      return;
    }
    const quantity = rawQty;
    const threshold = rawThreshold;
    const reason = (reasonDraft[productId] ?? '').trim() || undefined;
    setSavingId(productId);
    setError(null);
    setMsg(null);
    const res = await adjustSellerInventory(supabase, {
      productId,
      mode,
      quantity,
      lowStockThreshold: threshold,
      reason,
    });
    setSavingId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    setReasonDraft((prev) => ({ ...prev, [productId]: '' }));
    setMsg(
      `Inventory updated atomically (${mode}: available=${res.data?.available_quantity}, net=${res.data?.net_available}).`,
    );
    await load();
  }

  async function markOutOfStock(productId: string) {
    if (savingId) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setSavingId(productId);
    setError(null);
    setMsg(null);
    const res = await adjustSellerInventory(supabase, {
      productId,
      mode: 'set',
      quantity: 0,
      lowStockThreshold: Math.max(0, Math.floor(Number(thresholdDraft[productId] ?? 5))),
      reason: 'Marked out of stock by seller',
    });
    setSavingId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    setMsg('Product marked out of stock (recorded in inventory movements).');
    await load();
  }

  async function submitBatch(e: FormEvent) {
    e.preventDefault();
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBatchBusy(true);
    setError(null);
    setMsg(null);
    const res = await upsertSellerProductBatch(supabase, {
      productId: batchForm.productId,
      batchCode: batchForm.batchCode,
      totalQuantity: Number(batchForm.totalQuantity),
      availableQuantity: Number(batchForm.availableQuantity),
      harvestedAt: batchForm.harvestedAt || null,
      expiresAt: batchForm.expiresAt || null,
      minBatchOrderQty: batchForm.minBatchOrderQty ? Number(batchForm.minBatchOrderQty) : null,
      preorderClosesAt: batchForm.preorderClosesAt
        ? new Date(batchForm.preorderClosesAt).toISOString()
        : null,
    });
    setBatchBusy(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    setBatchForm((prev) => ({ ...prev, batchCode: '' }));
    setMsg(`Batch ${res.data?.batch_code} saved and recorded in inventory movements.`);
    await load();
  }

  const productName = (id: string) => products.find((p) => p.id === id)?.name ?? id.slice(0, 8);
  const today = new Date().toISOString().slice(0, 10);

  return (
    <div className="space-y-4 text-xs">
      <div className="plaz-panel space-y-4 p-5">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <div className="flex items-center gap-2 text-sm font-semibold text-white">
            <Boxes className="h-4 w-4 text-emerald-400" />
            <span>Standard Product Inventory (Atomic Adjustments)</span>
          </div>
          <div className="flex gap-2">
            <button
              type="button"
              onClick={() => setShowMovements((v) => !v)}
              className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
            >
              <History className="h-3.5 w-3.5" /> {showMovements ? 'Hide' : 'Show'} History ({movements.length})
            </button>
            <button
              type="button"
              onClick={() => void load()}
              className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
            >
              <RefreshCw className="h-3.5 w-3.5" /> Refresh
            </button>
          </div>
        </div>
        {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>}
        {msg && <div className="rounded border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-emerald-100">{msg}</div>}
        {loading ? (
          <div className="text-slate-400">Loading inventory...</div>
        ) : products.length === 0 ? (
          <div className="text-slate-400">Create a product first to manage its standard inventory.</div>
        ) : (
          <div className="space-y-2.5">
            {products.map((p) => {
              const inv = invByProd[p.id];
              const available = inv?.available_quantity ?? 0;
              const reserved = inv?.reserved_quantity ?? 0;
              const threshold = inv?.low_stock_threshold ?? 5;
              const net = Math.max(0, available - reserved);
              const isOut = !inv || net === 0;
              const isLow = inv && net > 0 && net <= threshold;
              return (
                <div
                  key={p.id}
                  className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3"
                >
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <div>
                      <span className="font-semibold text-white">{p.name}</span>
                      <code className="ml-1.5 text-sky-200">{p.sku}</code>
                      <div className="mt-0.5 text-[11px] text-slate-400">
                        Available: <strong className="text-slate-200">{available}</strong> · Reserved:{' '}
                        <strong className="text-slate-200">{reserved}</strong> · Net sellable:{' '}
                        <strong className="text-emerald-200">{net}</strong>
                      </div>
                    </div>
                    <div className="flex gap-1.5 text-[10px]">
                      {isOut && (
                        <span className="rounded-full border border-rose-400/30 bg-rose-500/15 px-2 py-0.5 text-rose-200">
                          Out of Stock
                        </span>
                      )}
                      {isLow && (
                        <span className="rounded-full border border-amber-400/30 bg-amber-500/15 px-2 py-0.5 text-amber-200">
                          Low Stock
                        </span>
                      )}
                      {!isOut && !isLow && (
                        <span className="rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2 py-0.5 text-emerald-200">
                          In Stock
                        </span>
                      )}
                    </div>
                  </div>
                  <div className="flex flex-wrap items-center gap-2">
                    <select
                      value={modeDraft[p.id] ?? 'set'}
                      onChange={(e) =>
                        setModeDraft((prev) => ({
                          ...prev,
                          [p.id]: e.target.value as InventoryAdjustMode,
                        }))
                      }
                      className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                    >
                      <option value="set">Set Total</option>
                      <option value="add">Add (+)</option>
                      <option value="reduce">Reduce (-)</option>
                    </select>
                    <input
                      type="number"
                      min={0}
                      value={qtyDraft[p.id] ?? '0'}
                      onChange={(e) => setQtyDraft((prev) => ({ ...prev, [p.id]: e.target.value }))}
                      className="w-20 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      aria-label="Quantity"
                    />
                    <label className="flex items-center gap-1 text-slate-300">
                      <span>Low Alert</span>
                      <input
                        type="number"
                        min={0}
                        value={thresholdDraft[p.id] ?? '5'}
                        onChange={(e) => setThresholdDraft((prev) => ({ ...prev, [p.id]: e.target.value }))}
                        className="w-16 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                      />
                    </label>
                    <input
                      placeholder="Reason (optional)"
                      value={reasonDraft[p.id] ?? ''}
                      onChange={(e) => setReasonDraft((prev) => ({ ...prev, [p.id]: e.target.value }))}
                      className="min-w-[140px] flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                    />
                    <button
                      type="button"
                      disabled={savingId === p.id}
                      onClick={() => void save(p.id)}
                      className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                    >
                      <Save className="h-3.5 w-3.5" /> Apply
                    </button>
                    {!isOut && (
                      <button
                        type="button"
                        disabled={savingId === p.id}
                        onClick={() => void markOutOfStock(p.id)}
                        className="rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 font-medium text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                      >
                        Mark Out of Stock
                      </button>
                    )}
                  </div>
                </div>
              );
            })}
          </div>
        )}

        {showMovements && (
          <div className="space-y-1.5 border-t border-white/10 pt-3">
            <div className="font-semibold text-slate-200">Recent Inventory Movements</div>
            {movements.length === 0 ? (
              <div className="text-slate-400">No inventory movements recorded yet.</div>
            ) : (
              <div className="max-h-56 space-y-1 overflow-y-auto">
                {movements.map((m) => (
                  <div
                    key={m.id}
                    className="flex flex-wrap items-center justify-between gap-2 rounded bg-white/5 px-2.5 py-1.5 text-[11px]"
                  >
                    <span>
                      <strong className="text-white">{productName(m.product_id)}</strong> ·{' '}
                      <code className="text-sky-200">{m.movement_type}</code> ({m.quantity_delta >= 0 ? `+${m.quantity_delta}` : m.quantity_delta})
                      {m.reason && <span className="text-slate-400"> — {m.reason}</span>}
                    </span>
                    <span className="text-slate-400">
                      {m.available_before ?? '—'} → {m.available_after ?? '—'} ·{' '}
                      {new Date(m.created_at).toLocaleString()}
                    </span>
                  </div>
                ))}
              </div>
            )}
          </div>
        )}
      </div>

      {/* Batch & Expiry Management */}
      <div className="plaz-panel space-y-3 p-5">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Layers className="h-4 w-4 text-sky-400" />
          <span>Batch, Expiry &amp; Pre-Order Capacity ({batches.length})</span>
        </div>
        {products.length > 0 && (
          <form onSubmit={(e) => void submitBatch(e)} className="grid gap-2 sm:grid-cols-4">
            <select
              required
              value={batchForm.productId}
              onChange={(e) => setBatchForm((b) => ({ ...b, productId: e.target.value }))}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
            >
              {products.map((p) => (
                <option key={p.id} value={p.id}>
                  {p.name}
                </option>
              ))}
            </select>
            <input
              required
              placeholder="Batch code (e.g. LOT-2026-A)"
              value={batchForm.batchCode}
              onChange={(e) => setBatchForm((b) => ({ ...b, batchCode: e.target.value }))}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
            />
            <input
              required
              type="number"
              min={0}
              placeholder="Total qty"
              value={batchForm.totalQuantity}
              onChange={(e) => setBatchForm((b) => ({ ...b, totalQuantity: e.target.value }))}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
            />
            <input
              required
              type="number"
              min={0}
              placeholder="Available qty"
              value={batchForm.availableQuantity}
              onChange={(e) => setBatchForm((b) => ({ ...b, availableQuantity: e.target.value }))}
              className="rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
            />
            <label className="text-[11px] text-slate-400">
              Harvest date
              <input
                type="date"
                value={batchForm.harvestedAt}
                onChange={(e) => setBatchForm((b) => ({ ...b, harvestedAt: e.target.value }))}
                className="mt-0.5 w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
              />
            </label>
            <label className="text-[11px] text-slate-400">
              Expiry / best-before
              <input
                type="date"
                value={batchForm.expiresAt}
                onChange={(e) => setBatchForm((b) => ({ ...b, expiresAt: e.target.value }))}
                className="mt-0.5 w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
              />
            </label>
            <label className="text-[11px] text-slate-400">
              Min batch order qty
              <input
                type="number"
                min={1}
                placeholder="Optional"
                value={batchForm.minBatchOrderQty}
                onChange={(e) => setBatchForm((b) => ({ ...b, minBatchOrderQty: e.target.value }))}
                className="mt-0.5 w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
              />
            </label>
            <label className="text-[11px] text-slate-400">
              Pre-order closes at
              <input
                type="datetime-local"
                value={batchForm.preorderClosesAt}
                onChange={(e) => setBatchForm((b) => ({ ...b, preorderClosesAt: e.target.value }))}
                className="mt-0.5 w-full rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
              />
            </label>
            <div className="sm:col-span-4">
              <button
                type="submit"
                disabled={batchBusy}
                className="rounded bg-sky-600 px-3 py-1.5 font-medium text-white hover:bg-sky-500 disabled:opacity-50"
              >
                {batchBusy ? 'Saving batch...' : 'Save Batch'}
              </button>
            </div>
          </form>
        )}
        {batches.length > 0 && (
          <div className="space-y-1.5">
            {batches.map((b) => {
              const expired = Boolean(b.expires_at && b.expires_at < today);
              return (
                <div
                  key={b.id}
                  className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 px-3 py-2 text-[11px]"
                >
                  <span>
                    <strong className="text-white">{productName(b.product_id)}</strong> ·{' '}
                    <code className="text-sky-200">{b.batch_code}</code> · Avail {b.available_quantity}/{b.total_quantity}
                  </span>
                  <span className={expired ? 'text-rose-300' : 'text-slate-400'}>
                    {b.expires_at ? `${expired ? 'EXPIRED ' : 'Exp '}${b.expires_at}` : 'No expiry'}
                  </span>
                </div>
              );
            })}
          </div>
        )}
      </div>
    </div>
  );
}

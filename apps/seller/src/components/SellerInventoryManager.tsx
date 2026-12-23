'use client';

import { useCallback, useEffect, useState } from 'react';
import { Boxes, RefreshCw, Save } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchSellerInventory,
  fetchSellerOwnProducts,
  isSupabaseConfigured,
  upsertSellerInventory,
  type SellerInventoryRow,
  type SellerProductRow,
} from '@plaz/api';

export function SellerInventoryManager() {
  const [loading, setLoading] = useState(true);
  const [savingId, setSavingId] = useState<string | null>(null);
  const [products, setProducts] = useState<SellerProductRow[]>([]);
  const [invByProd, setInvByProd] = useState<Record<string, SellerInventoryRow>>({});
  const [qtyDraft, setQtyDraft] = useState<Record<string, string>>({});
  const [thresholdDraft, setThresholdDraft] = useState<Record<string, string>>({});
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
    const [pRes, iRes] = await Promise.all([
      fetchSellerOwnProducts(supabase),
      fetchSellerInventory(supabase),
    ]);
    if (pRes.error) setError(pRes.error);
    if (iRes.error) setError(iRes.error);
    const prods = pRes.data ?? [];
    const invs = iRes.data ?? [];
    const map: Record<string, SellerInventoryRow> = {};
    const qMap: Record<string, string> = {};
    const tMap: Record<string, string> = {};
    for (const inv of invs) map[inv.product_id] = inv;
    for (const p of prods) {
      qMap[p.id] = String(map[p.id]?.available_quantity ?? 0);
      tMap[p.id] = String(map[p.id]?.low_stock_threshold ?? 5);
    }
    setProducts(prods);
    setInvByProd(map);
    setQtyDraft(qMap);
    setThresholdDraft(tMap);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function save(productId: string) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const available = Math.floor(Number(qtyDraft[productId]));
    const threshold = Math.floor(Number(thresholdDraft[productId] ?? 5));
    setSavingId(productId);
    setError(null);
    setMsg(null);
    const res = await upsertSellerInventory(supabase, productId, available, threshold);
    setSavingId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    setMsg('Inventory updated.');
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <Boxes className="h-4 w-4 text-emerald-400" />
          <span>Standard Product Inventory</span>
        </div>
        <button
          type="button"
          onClick={() => void load()}
          className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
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
            const reserved = inv?.reserved_quantity ?? 0;
            return (
              <div
                key={p.id}
                className="flex flex-wrap items-center justify-between gap-3 rounded border border-white/10 bg-plaz-navy-950/60 p-3"
              >
                <div>
                  <div className="font-semibold text-white">
                    {p.name} <code className="ml-1 text-sky-200">{p.sku}</code>
                  </div>
                  <div className="text-[11px] text-slate-400">
                    Reserved by active orders: <strong className="text-slate-200">{reserved}</strong>
                    {!inv && <span className="ml-2 text-amber-300">(Inventory row missing — required for checkout)</span>}
                  </div>
                </div>
                <div className="flex flex-wrap items-center gap-2">
                  <label className="flex items-center gap-1 text-slate-300">
                    <span>Available</span>
                    <input
                      type="number"
                      min={0}
                      value={qtyDraft[p.id] ?? '0'}
                      onChange={(e) => setQtyDraft((prev) => ({ ...prev, [p.id]: e.target.value }))}
                      className="w-20 rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                    />
                  </label>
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
                  <button
                    type="button"
                    disabled={savingId === p.id}
                    onClick={() => void save(p.id)}
                    className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                  >
                    <Save className="h-3.5 w-3.5" /> Save
                  </button>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

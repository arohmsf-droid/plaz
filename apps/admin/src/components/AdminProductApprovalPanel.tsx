'use client';

import { useCallback, useEffect, useState } from 'react';
import { CheckCircle2, RefreshCw, XCircle } from 'lucide-react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface AdminProductRow {
  id: string;
  seller_id: string;
  name: string;
  sku: string;
  base_price_inr: number;
  net_weight_kg: number;
  requires_cold_chain: boolean;
  approval_status: string;
  lifecycle_status: string;
  is_active: boolean;
  requires_rereview: boolean;
  material_change_note: string | null;
}

export function AdminProductApprovalPanel() {
  const [rows, setRows] = useState<AdminProductRow[]>([]);
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [noteById, setNoteById] = useState<Record<string, string>>({});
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
    const { data, error: qErr } = await supabase
      .from('products')
      .select('id,seller_id,name,sku,base_price_inr,net_weight_kg,requires_cold_chain,approval_status,lifecycle_status,is_active,requires_rereview,material_change_note')
      .order('updated_at', { ascending: false })
      .limit(100);
    if (qErr) setError(qErr.message);
    else setRows((data ?? []) as AdminProductRow[]);
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function decide(row: AdminProductRow, action: 'approve' | 'reject' | 'rereview') {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const note = (noteById[row.id] ?? '').trim();
    if ((action === 'reject' || action === 'rereview') && note.length < 5) {
      setError('Provide a clear review reason (min 5 characters) before rejecting or requesting corrections.');
      return;
    }
    setBusyId(row.id);
    setError(null);
    setMsg(null);
    const { data: userData } = await supabase.auth.getUser();
    const patch =
      action === 'approve'
        ? {
            approval_status: 'approved',
            lifecycle_status: 'published',
            is_active: true,
            requires_rereview: false,
            approved_by: userData.user?.id ?? null,
            approved_at: new Date().toISOString(),
            material_change_note: note || null,
          }
        : action === 'reject'
          ? {
              approval_status: 'rejected',
              lifecycle_status: 'rejected',
              is_active: false,
              material_change_note: note,
            }
          : {
              approval_status: 'pending',
              lifecycle_status: 'under_review',
              is_active: false,
              requires_rereview: true,
              material_change_note: note,
            };

    const { error: uErr } = await supabase.from('products').update(patch).eq('id', row.id);
    setBusyId(null);
    if (uErr) {
      setError(uErr.message);
      return;
    }
    setMsg(`Product "${row.name}" updated (${action}).`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="text-sm font-semibold text-white">Product Review &amp; Approval Queue ({rows.length})</div>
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
        <div className="text-slate-400">Loading products...</div>
      ) : rows.length === 0 ? (
        <div className="text-slate-400">No seller products submitted yet.</div>
      ) : (
        <div className="space-y-3">
          {rows.map((r) => (
            <div key={r.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
              <div className="flex flex-wrap items-center justify-between gap-2">
                <div>
                  <span className="font-semibold text-white">{r.name}</span>{' '}
                  <code className="text-sky-200">{r.sku}</code> · ₹{Number(r.base_price_inr).toFixed(2)} · {r.net_weight_kg} kg
                </div>
                <div className="flex gap-1.5 text-[10px]">
                  <span className="rounded border border-white/15 px-2 py-0.5 text-slate-200">
                    {r.approval_status} / {r.lifecycle_status}
                  </span>
                  <span className="rounded border border-white/15 px-2 py-0.5 text-slate-300">
                    {r.is_active ? 'Active' : 'Inactive'}
                  </span>
                </div>
              </div>
              <div className="flex flex-col gap-2 sm:flex-row">
                <input
                  placeholder="Review reason / correction note (required for reject or re-review)"
                  value={noteById[r.id] ?? ''}
                  onChange={(e) => setNoteById((prev) => ({ ...prev, [r.id]: e.target.value }))}
                  className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                />
                <div className="flex gap-1.5">
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void decide(r, 'approve')}
                    className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                  >
                    <CheckCircle2 className="h-3.5 w-3.5" /> Approve
                  </button>
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void decide(r, 'rereview')}
                    className="rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                  >
                    Needs Fix
                  </button>
                  <button
                    type="button"
                    disabled={busyId === r.id}
                    onClick={() => void decide(r, 'reject')}
                    className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                  >
                    <XCircle className="h-3.5 w-3.5" /> Reject
                  </button>
                </div>
              </div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

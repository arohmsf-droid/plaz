'use client';

import { useCallback, useEffect, useState } from 'react';
import {
  AlertTriangle,
  CheckCircle2,
  History,
  RefreshCw,
  Truck,
  XCircle,
} from 'lucide-react';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  reviewDeliveryPartner,
  type PartnerReviewAction,
} from '@plaz/api';

interface PartnerRow {
  id: string;
  partner_code: string;
  partner_type: string | null;
  business_name: string | null;
  home_hub_id: string | null;
  vehicle_type: string;
  vehicle_registration: string | null;
  has_cold_box: boolean;
  capacity_kg: number | null;
  operating_postal_codes: string[] | null;
  driving_licence_masked: string | null;
  status: string;
  is_available: boolean;
  review_note: string | null;
  approved_at: string | null;
  created_at: string;
}

interface HubOption {
  id: string;
  code: string;
  name: string;
}

interface AuditEntry {
  id: string;
  entity_id: string;
  action: string;
  created_at: string;
}

function statusPill(status: string): string {
  if (status === 'active') return 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200';
  if (status === 'rejected' || status === 'suspended') {
    return 'border-rose-400/30 bg-rose-500/15 text-rose-200';
  }
  return 'border-amber-400/30 bg-amber-500/15 text-amber-200';
}

export function AdminPartnerReviewPanel() {
  const [partners, setPartners] = useState<PartnerRow[]>([]);
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [auditsByPartner, setAuditsByPartner] = useState<Record<string, AuditEntry[]>>({});
  const [noteById, setNoteById] = useState<Record<string, string>>({});
  const [hubById, setHubById] = useState<Record<string, string>>({});
  const [busyId, setBusyId] = useState<string | null>(null);
  const [loading, setLoading] = useState(true);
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

    const [{ data: dpRows, error: dpErr }, { data: hubRows }] = await Promise.all([
      supabase
        .from('delivery_partners')
        .select(
          'id,partner_code,partner_type,business_name,home_hub_id,vehicle_type,vehicle_registration,has_cold_box,capacity_kg,operating_postal_codes,driving_licence_masked,status,is_available,review_note,approved_at,created_at',
        )
        .order('created_at', { ascending: false })
        .limit(100),
      supabase.from('collection_hubs').select('id,code,name').eq('is_active', true).order('code'),
    ]);

    if (dpErr) {
      setError(dpErr.message);
      setLoading(false);
      return;
    }
    const list = (dpRows ?? []) as PartnerRow[];
    setPartners(list);
    setHubs((hubRows ?? []) as HubOption[]);

    const hMap: Record<string, string> = {};
    for (const p of list) {
      if (p.home_hub_id) hMap[p.id] = p.home_hub_id;
    }
    setHubById(hMap);

    const ids = list.map((p) => p.id);
    if (ids.length > 0) {
      const { data: aRows } = await supabase
        .from('audit_logs')
        .select('id,entity_id,action,created_at')
        .eq('entity_table', 'delivery_partners')
        .in('entity_id', ids)
        .order('created_at', { ascending: false })
        .limit(200);
      const aMap: Record<string, AuditEntry[]> = {};
      for (const a of (aRows ?? []) as AuditEntry[]) {
        (aMap[a.entity_id] ??= []).push(a);
      }
      setAuditsByPartner(aMap);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function act(p: PartnerRow, action: PartnerReviewAction) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(p.id);
    setError(null);
    setMsg(null);
    const res = await reviewDeliveryPartner(supabase, {
      partnerId: p.id,
      action,
      note: (noteById[p.id] ?? '').trim() || undefined,
      homeHubId: hubById[p.id] || undefined,
    });
    setBusyId(null);
    if (res.error) {
      setError(res.error);
      return;
    }
    setNoteById((prev) => ({ ...prev, [p.id]: '' }));
    setMsg(`Partner ${p.partner_code} updated via atomic review_delivery_partner (${action}).`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <Truck className="h-4 w-4 text-sky-400" />
          <div>
            <h2 className="text-sm font-semibold text-white">
              Delivery Partner Verification &amp; Operations ({partners.length})
            </h2>
            <p className="text-[11px] text-slate-400">
              Uses atomic <code className="text-sky-200">review_delivery_partner()</code> RPC.
              Reject/suspend immediately forces partner offline.
            </p>
          </div>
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
        <div className="text-slate-400">Loading delivery partners...</div>
      ) : partners.length === 0 ? (
        <div className="text-slate-400">No delivery partners registered yet.</div>
      ) : (
        <div className="space-y-3">
          {partners.map((p) => {
            const audits = (auditsByPartner[p.id] ?? []).slice(0, 4);
            return (
              <div key={p.id} className="space-y-2.5 rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4">
                <div className="flex flex-wrap items-start justify-between gap-2">
                  <div>
                    <div className="text-sm font-semibold text-white">
                      {p.partner_code}{' '}
                      {p.business_name && <span className="font-normal text-slate-300">· {p.business_name}</span>}
                    </div>
                    <div className="text-[11px] text-slate-400">
                      {p.partner_type ?? 'individual'} · {p.vehicle_type}
                      {p.vehicle_registration ? ` (${p.vehicle_registration})` : ''}
                      {p.has_cold_box ? ' · Cold-box' : ''}
                      {p.capacity_kg ? ` · ${p.capacity_kg} kg` : ''}
                      {p.driving_licence_masked ? ` · DL: ${p.driving_licence_masked}` : ''}
                    </div>
                  </div>
                  <div className="flex flex-wrap gap-1.5 text-[10px]">
                    <span className={`rounded border px-2 py-0.5 ${statusPill(p.status)}`}>
                      {p.status}
                    </span>
                    <span
                      className={`rounded border px-2 py-0.5 ${
                        p.is_available
                          ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200'
                          : 'border-white/15 bg-white/5 text-slate-300'
                      }`}
                    >
                      {p.is_available ? 'Online' : 'Offline'}
                    </span>
                  </div>
                </div>

                {p.review_note && (
                  <div className="rounded border border-white/10 bg-white/5 px-2.5 py-1.5 text-[11px] text-slate-200">
                    <strong>Latest note:</strong> {p.review_note}
                  </div>
                )}

                {audits.length > 0 && (
                  <div className="flex flex-wrap items-center gap-2 text-[10px] text-slate-400">
                    <History className="h-3 w-3" />
                    {audits.map((a) => (
                      <span key={a.id} className="rounded bg-white/5 px-1.5 py-0.5">
                        {a.action} ({new Date(a.created_at).toLocaleDateString()})
                      </span>
                    ))}
                  </div>
                )}

                <div className="flex flex-col gap-2 sm:flex-row">
                  <select
                    value={hubById[p.id] ?? ''}
                    onChange={(e) => setHubById((prev) => ({ ...prev, [p.id]: e.target.value }))}
                    className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1.5 text-white"
                  >
                    <option value="">Home hub (optional)</option>
                    {hubs.map((h) => (
                      <option key={h.id} value={h.id}>
                        {h.code} — {h.name}
                      </option>
                    ))}
                  </select>
                  <input
                    placeholder="Decision note (min 5 chars required for reject/more_info/suspend)"
                    value={noteById[p.id] ?? ''}
                    onChange={(e) => setNoteById((prev) => ({ ...prev, [p.id]: e.target.value }))}
                    className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1.5 text-white"
                  />
                  <div className="flex flex-wrap gap-1.5">
                    {p.status !== 'active' && (
                      <button
                        type="button"
                        disabled={busyId === p.id}
                        onClick={() => void act(p, p.status === 'suspended' ? 'reactivate' : 'approve')}
                        className="inline-flex items-center gap-1 rounded bg-emerald-600 px-2.5 py-1 font-medium text-white hover:bg-emerald-500 disabled:opacity-50"
                      >
                        <CheckCircle2 className="h-3.5 w-3.5" /> {p.status === 'suspended' ? 'Reactivate' : 'Approve'}
                      </button>
                    )}
                    <button
                      type="button"
                      disabled={busyId === p.id}
                      onClick={() => void act(p, 'more_info')}
                      className="inline-flex items-center gap-1 rounded border border-amber-400/30 bg-amber-500/15 px-2.5 py-1 text-amber-100 hover:bg-amber-500/25 disabled:opacity-50"
                    >
                      <AlertTriangle className="h-3.5 w-3.5" /> More Info
                    </button>
                    <button
                      type="button"
                      disabled={busyId === p.id}
                      onClick={() => void act(p, 'reject')}
                      className="inline-flex items-center gap-1 rounded border border-rose-400/30 bg-rose-500/15 px-2.5 py-1 text-rose-100 hover:bg-rose-500/25 disabled:opacity-50"
                    >
                      <XCircle className="h-3.5 w-3.5" /> Reject
                    </button>
                    {p.status === 'active' && (
                      <button
                        type="button"
                        disabled={busyId === p.id}
                        onClick={() => void act(p, 'suspend')}
                        className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-slate-200 hover:bg-white/10 disabled:opacity-50"
                      >
                        Suspend
                      </button>
                    )}
                  </div>
                </div>
              </div>
            );
          })}
        </div>
      )}
    </div>
  );
}

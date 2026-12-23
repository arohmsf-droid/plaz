'use client';

import { useCallback, useEffect, useState } from 'react';
import { RefreshCw, ShieldCheck } from 'lucide-react';
import {
  adminResolveDeliveryComplaint,
  createBrowserSupabaseClient,
  fetchDeliveryComplaints,
  fetchDeliveryPodRecords,
  isSupabaseConfigured,
  type DeliveryComplaintRow,
  type DeliveryPodRecord,
} from '@plaz/api';

export function AdminDeliveryComplaintsPanel() {
  const [complaints, setComplaints] = useState<DeliveryComplaintRow[]>([]);
  const [podsByOrder, setPodsByOrder] = useState<Record<string, DeliveryPodRecord>>({});
  const [statusPick, setStatusPick] = useState<Record<string, 'investigating' | 'resolved' | 'closed'>>({});
  const [notesById, setNotesById] = useState<Record<string, string>>({});
  const [loading, setLoading] = useState(true);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setLoading(false);
      return;
    }
    setLoading(true);
    setError(null);
    const cRes = await fetchDeliveryComplaints(supabase);
    if (cRes.error || !cRes.data) {
      setError(cRes.error ?? 'Failed to load delivery complaints.');
      setLoading(false);
      return;
    }
    setComplaints(cRes.data);
    const orderIds = cRes.data.map((c) => c.order_id).filter((v): v is string => Boolean(v));
    if (orderIds.length > 0) {
      const pRes = await fetchDeliveryPodRecords(supabase, orderIds);
      if (!pRes.error && pRes.data) {
        const map: Record<string, DeliveryPodRecord> = {};
        for (const p of pRes.data) map[p.order_id] = p;
        setPodsByOrder(map);
      }
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function resolve(c: DeliveryComplaintRow) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusyId(c.id);
    setError(null);
    setMsg(null);
    const res = await adminResolveDeliveryComplaint(
      supabase,
      c.id,
      statusPick[c.id] ?? 'resolved',
      notesById[c.id] ?? '',
    );
    setBusyId(null);
    if (res.error || !res.data) {
      setError(res.error ?? 'Failed to resolve complaint.');
      return;
    }
    setMsg(`Complaint ${c.ticket_number} updated to ${res.data.status} (no automatic financial changes).`);
    await load();
  }

  return (
    <div className="plaz-panel space-y-4 p-5 text-xs">
      <div className="flex items-center justify-between gap-2">
        <div className="flex items-center gap-2 text-sm font-semibold text-white">
          <ShieldCheck className="h-4 w-4 text-sky-400" />
          <span>Delivery Complaints &amp; POD Review ({complaints.length})</span>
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
        <div className="text-slate-400">Loading delivery complaints...</div>
      ) : complaints.length === 0 ? (
        <div className="text-slate-400">No delivery complaints reported yet.</div>
      ) : (
        <div className="space-y-3">
          {complaints.map((c) => {
            const pod = c.order_id ? podsByOrder[c.order_id] : undefined;
            return (
              <div key={c.id} className="space-y-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3.5">
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <div>
                    <code className="text-sky-200">{c.ticket_number}</code> · <strong>{c.subject}</strong>
                  </div>
                  <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
                    {c.status}
                  </span>
                </div>
                <div className="text-slate-300">{c.description}</div>
                {pod && (
                  <div className="rounded border border-sky-400/20 bg-sky-500/10 p-2 text-[11px] text-sky-100">
                    POD Evidence: <code className="text-white">{pod.evidence_id.slice(0, 8)}</code> · GPS:{' '}
                    {pod.gps_latitude.toFixed(5)}, {pod.gps_longitude.toFixed(5)} · Drop:{' '}
                    {pod.drop_location_snapshot} · Delivered:{' '}
                    {new Date(pod.delivered_at).toLocaleString('en-IN')} · Partner:{' '}
                    <code>{pod.delivery_partner_id.slice(0, 8)}</code>
                  </div>
                )}
                {c.resolution_notes && (
                  <div className="text-[11px] text-emerald-200">Previous notes: {c.resolution_notes}</div>
                )}
                <div className="flex flex-col gap-2 sm:flex-row">
                  <select
                    value={statusPick[c.id] ?? 'resolved'}
                    onChange={(e) =>
                      setStatusPick((prev) => ({
                        ...prev,
                        [c.id]: e.target.value as 'investigating' | 'resolved' | 'closed',
                      }))
                    }
                    className="rounded border border-white/15 bg-plaz-navy-950/80 px-2 py-1 text-white"
                  >
                    <option value="investigating">investigating</option>
                    <option value="resolved">resolved</option>
                    <option value="closed">closed</option>
                  </select>
                  <input
                    placeholder="Admin resolution notes (min 10 chars required)"
                    value={notesById[c.id] ?? ''}
                    onChange={(e) => setNotesById((prev) => ({ ...prev, [c.id]: e.target.value }))}
                    className="flex-1 rounded border border-white/15 bg-plaz-navy-950/80 px-2.5 py-1 text-white"
                  />
                  <button
                    type="button"
                    disabled={busyId === c.id}
                    onClick={() => void resolve(c)}
                    className="rounded bg-sky-600 px-3 py-1 font-medium text-white hover:bg-sky-500 disabled:opacity-50"
                  >
                    Save Resolution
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

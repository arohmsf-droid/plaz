'use client';

import { useCallback, useEffect, useState } from 'react';
import { RefreshCw } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchPartnerAssignments,
  fetchPartnerShipments,
  fetchPublicCollectionHubs,
  isSupabaseConfigured,
  type CustomerShipmentSummary,
  type PartnerAssignmentRow,
  type PublicCollectionHub,
} from '@plaz/api';

interface Props {
  mode: 'hubs' | 'earnings';
}

export function PartnerLiveData({ mode }: Props) {
  const [loading, setLoading] = useState(false);
  const [configured, setConfigured] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [hubs, setHubs] = useState<PublicCollectionHub[]>([]);
  const [shipments, setShipments] = useState<CustomerShipmentSummary[]>([]);
  const [assignments, setAssignments] = useState<PartnerAssignmentRow[]>([]);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setConfigured(false);
      return;
    }
    setConfigured(true);
    setLoading(true);
    setError(null);
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setLoading(false);
      return;
    }
    if (mode === 'hubs') {
      const [hRes, sRes] = await Promise.all([
        fetchPublicCollectionHubs(supabase),
        fetchPartnerShipments(supabase),
      ]);
      if (hRes.error) setError(hRes.error);
      else setHubs(hRes.data ?? []);
      if (sRes.error) setError((prev) => prev ?? sRes.error);
      else setShipments(sRes.data ?? []);
    } else {
      const aRes = await fetchPartnerAssignments(supabase);
      if (aRes.error) setError(aRes.error);
      else setAssignments(aRes.data ?? []);
    }
    setLoading(false);
  }, [mode]);

  useEffect(() => {
    void load();
  }, [load]);

  const totalEarned = assignments
    .filter((a) => a.status === 'completed')
    .reduce((sum, a) => sum + Number(a.partner_payout_inr ?? 0), 0);

  return (
    <div className="mt-4 space-y-3 text-xs">
      <div className="flex items-center justify-between">
        <span className="font-semibold text-white">
          {mode === 'hubs' ? 'Active Collection Hubs & Assigned Shipments' : `Completed Payouts: ₹${totalEarned.toFixed(2)}`}
        </span>
        {configured && (
          <button
            type="button"
            onClick={() => void load()}
            className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10"
          >
            <RefreshCw className="h-3 w-3" /> Refresh
          </button>
        )}
      </div>

      {!configured ? (
        <div className="text-slate-400">Connect Supabase Cloud to load live partner data.</div>
      ) : loading ? (
        <div className="text-slate-400">Loading...</div>
      ) : error ? (
        <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-rose-100">{error}</div>
      ) : mode === 'hubs' ? (
        <div className="space-y-3">
          {hubs.length === 0 ? (
            <div className="text-slate-400">No active collection hubs published.</div>
          ) : (
            <div className="grid gap-2 sm:grid-cols-2">
              {hubs.map((h) => (
                <div key={h.id} className="rounded border border-white/10 bg-plaz-navy-950/60 p-3">
                  <div className="font-medium text-white">{h.name} ({h.code})</div>
                  <div className="text-[11px] text-slate-400">
                    {h.city}, {h.state} · {h.has_cold_storage ? 'Cold storage' : 'Ambient'}
                  </div>
                </div>
              ))}
            </div>
          )}
          <div className="text-[11px] text-slate-300">
            Assigned shipments visible: <strong>{shipments.length}</strong>
          </div>
        </div>
      ) : assignments.length === 0 ? (
        <div className="text-slate-400">No assignments or completed payouts yet.</div>
      ) : (
        <div className="space-y-2">
          {assignments.map((a) => (
            <div
              key={a.id}
              className="flex flex-wrap items-center justify-between gap-2 rounded border border-white/10 bg-plaz-navy-950/60 p-3"
            >
              <div>
                <div className="font-medium text-white">{a.assignment_type} · {a.status}</div>
                <div className="text-[11px] text-slate-400">
                  Shipment: {a.shipment_id.slice(0, 8)} · Verified:{' '}
                  {a.pod_verified ? 'POD' : a.delivery_otp_verified ? 'OTP' : 'No'}
                </div>
              </div>
              <div className="font-semibold text-amber-200">₹{Number(a.partner_payout_inr).toFixed(2)}</div>
            </div>
          ))}
        </div>
      )}
    </div>
  );
}

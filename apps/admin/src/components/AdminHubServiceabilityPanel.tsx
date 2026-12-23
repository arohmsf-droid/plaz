'use client';

import { useCallback, useEffect, useState } from 'react';
import { MapPin, Plus, RefreshCw, Search } from 'lucide-react';
import {
  adminUpsertHubPostalCode,
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  isValidIndianPinCode,
  listHubPostalCodes,
  type HubPostalCodeRow,
} from '@plaz/api';

interface HubOption {
  id: string;
  code: string;
  name: string;
  hub_type: string;
  postal_code: string;
  is_active: boolean;
}

export function AdminHubServiceabilityPanel() {
  const [loading, setLoading] = useState(true);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [notice, setNotice] = useState<string | null>(null);
  const [hubs, setHubs] = useState<HubOption[]>([]);
  const [rows, setRows] = useState<HubPostalCodeRow[]>([]);
  const [hubFilter, setHubFilter] = useState('');
  const [pinSearch, setPinSearch] = useState('');
  const [selectedHubId, setSelectedHubId] = useState('');
  const [newPin, setNewPin] = useState('');
  const [reason, setReason] = useState('');

  const loadData = useCallback(async () => {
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

    const [hubsRes, pinsRes] = await Promise.all([
      supabase
        .from('collection_hubs')
        .select('id, code, name, hub_type, postal_code, is_active')
        .order('code', { ascending: true }),
      listHubPostalCodes(supabase),
    ]);

    if (hubsRes.error) {
      setError(hubsRes.error.message);
    } else {
      const list = (hubsRes.data ?? []) as HubOption[];
      setHubs(list);
      setSelectedHubId((prev) => prev || list[0]?.id || '');
    }

    if (pinsRes.error) {
      setError(pinsRes.error);
    } else {
      setRows(pinsRes.data);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void loadData();
  }, [loadData]);

  async function handleAddMapping(e: React.FormEvent) {
    e.preventDefault();
    setNotice(null);
    setError(null);
    if (!selectedHubId) {
      setError('Select a collection hub first.');
      return;
    }
    const cleanPin = newPin.trim();
    if (!isValidIndianPinCode(cleanPin)) {
      setError('Invalid PIN code. Enter exactly 6 numeric digits.');
      return;
    }
    if (rows.some((r) => r.hub_id === selectedHubId && r.postal_code === cleanPin && r.is_active)) {
      setError(`PIN ${cleanPin} is already active for the selected hub.`);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    const res = await adminUpsertHubPostalCode(supabase, {
      hubId: selectedHubId,
      postalCode: cleanPin,
      isActive: true,
      reason,
    });
    setBusy(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    setNotice(`PIN ${cleanPin} activated.`);
    setNewPin('');
    setReason('');
    await loadData();
  }

  async function handleToggle(row: HubPostalCodeRow) {
    const nextActive = !row.is_active;
    if (
      !nextActive &&
      typeof window !== 'undefined' &&
      !window.confirm(`Deactivate PIN ${row.postal_code} for hub ${row.collection_hubs?.code ?? row.hub_id}? History will be preserved.`)
    ) {
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    setNotice(null);
    const res = await adminUpsertHubPostalCode(supabase, {
      hubId: row.hub_id,
      postalCode: row.postal_code,
      isActive: nextActive,
      reason: nextActive ? 'Reactivated from Admin UI' : 'Deactivated from Admin UI',
    });
    setBusy(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    setNotice(`PIN ${row.postal_code} ${nextActive ? 'activated' : 'deactivated'}.`);
    await loadData();
  }

  const filtered = rows.filter((r) => {
    if (hubFilter && r.hub_id !== hubFilter) return false;
    if (pinSearch.trim() && !r.postal_code.includes(pinSearch.trim())) return false;
    return true;
  });

  return (
    <section className="plaz-panel space-y-4 p-5">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div className="flex items-center gap-2">
          <MapPin className="h-4 w-4 text-sky-400" />
          <div>
            <h2 className="text-sm font-semibold text-white">PIN-Code Serviceability</h2>
            <p className="text-xs text-slate-400">
              Manage normalized <code className="text-sky-200">public.hub_serviceable_postal_codes</code> (ops_admin only, audited).
            </p>
          </div>
        </div>
        <button
          type="button"
          onClick={() => void loadData()}
          disabled={loading || busy}
          className="inline-flex items-center gap-1.5 rounded-lg border border-white/15 bg-white/5 px-3 py-1.5 text-xs text-slate-200 hover:bg-white/10 disabled:opacity-50"
        >
          <RefreshCw className="h-3.5 w-3.5" /> Refresh
        </button>
      </div>

      {error && (
        <div className="rounded-lg border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">
          {error}
        </div>
      )}
      {notice && (
        <div className="rounded-lg border border-emerald-400/30 bg-emerald-500/10 p-2.5 text-xs text-emerald-100">
          {notice}
        </div>
      )}

      <form onSubmit={(e) => void handleAddMapping(e)} className="grid gap-3 rounded-lg border border-white/10 bg-plaz-navy-950/50 p-3 sm:grid-cols-4">
        <select
          aria-label="Select Hub"
          value={selectedHubId}
          onChange={(e) => setSelectedHubId(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950 px-2.5 py-2 text-xs text-white"
        >
          {hubs.length === 0 && <option value="">No hubs available</option>}
          {hubs.map((h) => (
            <option key={h.id} value={h.id}>
              {h.code} ({h.hub_type})
            </option>
          ))}
        </select>
        <input
          type="text"
          inputMode="numeric"
          maxLength={6}
          placeholder="6-digit PIN (e.g. 560038)"
          value={newPin}
          onChange={(e) => setNewPin(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950 px-2.5 py-2 text-xs text-white"
        />
        <input
          type="text"
          placeholder="Reason (optional)"
          value={reason}
          onChange={(e) => setReason(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950 px-2.5 py-2 text-xs text-white"
        />
        <button
          type="submit"
          disabled={busy || hubs.length === 0}
          className="inline-flex items-center justify-center gap-1.5 rounded-lg bg-blue-600 px-3 py-2 text-xs font-semibold text-white hover:bg-blue-500 disabled:opacity-50"
        >
          <Plus className="h-3.5 w-3.5" /> Add / Activate PIN
        </button>
      </form>

      <div className="flex flex-wrap gap-2">
        <div className="relative">
          <Search className="pointer-events-none absolute left-2.5 top-2 h-3.5 w-3.5 text-slate-400" />
          <input
            type="text"
            placeholder="Search PIN..."
            value={pinSearch}
            onChange={(e) => setPinSearch(e.target.value)}
            className="rounded border border-white/15 bg-plaz-navy-950/70 py-1.5 pl-8 pr-2.5 text-xs text-white"
          />
        </div>
        <select
          aria-label="Filter by Hub"
          value={hubFilter}
          onChange={(e) => setHubFilter(e.target.value)}
          className="rounded border border-white/15 bg-plaz-navy-950/70 px-2.5 py-1.5 text-xs text-white"
        >
          <option value="">All hubs</option>
          {hubs.map((h) => (
            <option key={h.id} value={h.id}>
              {h.code} — {h.name}
            </option>
          ))}
        </select>
      </div>

      {loading ? (
        <div className="text-xs text-slate-400">Loading PIN serviceability mappings...</div>
      ) : filtered.length === 0 ? (
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/40 p-4 text-xs text-slate-400">
          No PIN-code serviceability mappings match the current filter.
        </div>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full text-left text-xs">
            <thead className="border-b border-white/10 text-slate-400">
              <tr>
                <th className="py-2 pr-3">PIN Code</th>
                <th className="py-2 pr-3">Hub Code</th>
                <th className="py-2 pr-3">Hub Type</th>
                <th className="py-2 pr-3">Status</th>
                <th className="py-2 pr-3 text-right">Action</th>
              </tr>
            </thead>
            <tbody className="divide-y divide-white/5 text-slate-200">
              {filtered.map((row) => (
                <tr key={row.id}>
                  <td className="py-2 pr-3 font-mono">{row.postal_code}</td>
                  <td className="py-2 pr-3">{row.collection_hubs?.code ?? row.hub_id}</td>
                  <td className="py-2 pr-3">{row.collection_hubs?.hub_type ?? '—'}</td>
                  <td className="py-2 pr-3">
                    <span
                      className={
                        row.is_active
                          ? 'rounded-full border border-emerald-400/30 bg-emerald-500/15 px-2 py-0.5 text-[10px] text-emerald-200'
                          : 'rounded-full border border-slate-400/30 bg-slate-500/15 px-2 py-0.5 text-[10px] text-slate-300'
                      }
                    >
                      {row.is_active ? 'Active' : 'Inactive'}
                    </span>
                  </td>
                  <td className="py-2 pr-3 text-right">
                    <button
                      type="button"
                      disabled={busy}
                      onClick={() => void handleToggle(row)}
                      className="rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10 disabled:opacity-50"
                    >
                      {row.is_active ? 'Deactivate' : 'Activate'}
                    </button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </section>
  );
}

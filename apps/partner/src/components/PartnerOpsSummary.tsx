'use client';

import { useEffect, useState } from 'react';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

interface OpsCounts {
  pendingPickups: number;
  hubTransfers: number;
  lastMile: number;
  completed: number;
  exceptions: number;
}

export function PartnerOpsSummary() {
  const [counts, setCounts] = useState<OpsCounts | null>(null);
  const [error, setError] = useState<string | null>(null);

  useEffect(() => {
    if (!isSupabaseConfigured()) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    void supabase
      .from('delivery_assignments')
      .select('assignment_type,status')
      .limit(200)
      .then(({ data, error: queryErr }) => {
        if (queryErr) {
          setError(queryErr.message);
          return;
        }
        if (!data) return;
        const c: OpsCounts = {
          pendingPickups: 0,
          hubTransfers: 0,
          lastMile: 0,
          completed: 0,
          exceptions: 0,
        };
        for (const row of data as Array<{ assignment_type: string; status: string }>) {
          const active = ['assigned', 'accepted', 'picked_up', 'in_transit'].includes(row.status);
          if (row.status === 'completed') c.completed += 1;
          else if (row.status === 'failed') c.exceptions += 1;
          else if (active && row.assignment_type === 'pickup') c.pendingPickups += 1;
          else if (active && row.assignment_type === 'hub_transfer') c.hubTransfers += 1;
          else if (active && row.assignment_type === 'last_mile') c.lastMile += 1;
        }
        setCounts(c);
      });
  }, []);

  if (error) {
    return (
      <div className="rounded-lg border border-rose-500/30 bg-rose-950/30 px-4 py-3 text-xs text-rose-200">
        Unable to load operations summary: {error}
      </div>
    );
  }

  if (!counts) return null;

  const cards = [
    { label: 'Pending Pickups', value: counts.pendingPickups, cls: 'text-amber-300' },
    { label: 'Hub Transfers', value: counts.hubTransfers, cls: 'text-sky-300' },
    { label: 'Last-Mile Tasks', value: counts.lastMile, cls: 'text-indigo-300' },
    { label: 'Completed', value: counts.completed, cls: 'text-emerald-300' },
    { label: 'Exceptions', value: counts.exceptions, cls: 'text-rose-300' },
  ];

  return (
    <div className="grid grid-cols-2 gap-3 sm:grid-cols-5">
      {cards.map((card) => (
        <div key={card.label} className="plaz-panel p-3.5 text-center">
          <div className={`text-xl font-bold ${card.cls}`}>{card.value}</div>
          <div className="mt-0.5 text-[11px] text-slate-400">{card.label}</div>
        </div>
      ))}
    </div>
  );
}

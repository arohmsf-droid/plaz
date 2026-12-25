'use client';

import { useEffect, useState } from 'react';
import { Database, Download, RefreshCw } from 'lucide-react';
import { createBrowserSupabaseClient, escapeSafeCsvCell, isSupabaseConfigured } from '@plaz/api';

interface LiveTableBrowserProps {
  tableName: string;
  columns: string[];
  allowStatusAction?: {
    column: string;
    approveValue: string;
    rejectValue: string;
  };
}

export function LiveTableBrowser({
  tableName,
  columns,
  allowStatusAction,
}: LiveTableBrowserProps) {
  const [rows, setRows] = useState<Array<Record<string, unknown>>>([]);
  const [loading, setLoading] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [configured, setConfigured] = useState(false);

  async function load() {
    if (!isSupabaseConfigured()) {
      setConfigured(false);
      return;
    }
    setConfigured(true);
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setLoading(true);
    setError(null);
    const { data, error: queryErr } = await supabase
      .from(tableName)
      .select(columns.join(','))
      .limit(50);

    if (queryErr) {
      setError(queryErr.message);
      setRows([]);
    } else {
      setRows((data ?? []) as unknown as Array<Record<string, unknown>>);
    }
    setLoading(false);
  }

  useEffect(() => {
    void load();
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [tableName]);

  async function updateRowStatus(id: string, nextStatus: string) {
    if (!allowStatusAction) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { error: updErr } = await supabase
      .from(tableName)
      .update({ [allowStatusAction.column]: nextStatus })
      .eq('id', id);
    if (updErr) {
      setError(updErr.message);
      return;
    }
    await load();
  }

  function exportCsv() {
    const header = columns.map((c) => escapeSafeCsvCell(c)).join(',');
    const body = rows
      .map((row) => columns.map((c) => escapeSafeCsvCell(row[c])).join(','))
      .join('\n');
    const blob = new Blob([`${header}\n${body}`], { type: 'text/csv;charset=utf-8;' });
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = `plaz-${tableName}.csv`;
    a.click();
    URL.revokeObjectURL(url);
  }

  if (!configured) {
    return (
      <div className="plaz-panel flex items-center gap-3 p-4 text-xs text-slate-300">
        <Database className="h-4 w-4 shrink-0 text-amber-300" />
        <span>
          Live table view for <code className="text-sky-200">public.{tableName}</code> activates
          automatically once <code className="text-slate-200">apps/admin/.env.local</code> is
          connected to your Supabase Cloud project. Zero fake records are injected.
        </span>
      </div>
    );
  }

  return (
    <div className="plaz-panel overflow-hidden">
      <div className="flex flex-wrap items-center justify-between gap-2 border-b border-white/10 px-4 py-3">
        <div className="text-xs font-medium text-slate-300">
          Live Query: <code className="text-sky-200">public.{tableName}</code> ({rows.length} rows)
        </div>
        <div className="flex items-center gap-2">
          <button
            type="button"
            onClick={() => void load()}
            className="inline-flex items-center gap-1.5 rounded-lg border border-white/10 bg-white/5 px-2.5 py-1 text-xs text-slate-200 hover:bg-white/10"
          >
            <RefreshCw className="h-3.5 w-3.5" />
            Refresh
          </button>
          <button
            type="button"
            disabled={rows.length === 0}
            onClick={exportCsv}
            className="inline-flex items-center gap-1.5 rounded-lg border border-white/10 bg-white/5 px-2.5 py-1 text-xs text-slate-200 hover:bg-white/10 disabled:opacity-40"
          >
            <Download className="h-3.5 w-3.5" />
            CSV
          </button>
        </div>
      </div>

      {error && (
        <div className="m-4 rounded-lg border border-red-400/30 bg-red-500/15 p-3 text-xs text-red-100">
          {error}
        </div>
      )}

      <div className="overflow-x-auto">
        <table className="w-full text-left text-xs">
          <thead className="border-b border-white/10 bg-plaz-navy-950/60 text-[10px] uppercase tracking-wider text-slate-400">
            <tr>
              {columns.map((c) => (
                <th key={c} className="px-4 py-2.5 font-semibold">
                  {c}
                </th>
              ))}
              {allowStatusAction && <th className="px-4 py-2.5 font-semibold">Actions</th>}
            </tr>
          </thead>
          <tbody className="divide-y divide-white/5 text-slate-200">
            {loading ? (
              <tr>
                <td colSpan={columns.length + 1} className="px-4 py-6 text-center text-slate-400">
                  Loading records…
                </td>
              </tr>
            ) : rows.length === 0 ? (
              <tr>
                <td colSpan={columns.length + 1} className="px-4 py-6 text-center text-slate-400">
                  No records found in public.{tableName}.
                </td>
              </tr>
            ) : (
              rows.map((row, idx) => (
                <tr key={String(row.id ?? idx)} className="hover:bg-white/5">
                  {columns.map((c) => (
                    <td key={c} className="max-w-[220px] truncate px-4 py-2.5">
                      {row[c] === null || row[c] === undefined ? '—' : String(row[c])}
                    </td>
                  ))}
                  {allowStatusAction && typeof row.id === 'string' && (
                    <td className="flex gap-1.5 px-4 py-2">
                      <button
                        type="button"
                        onClick={() => void updateRowStatus(row.id as string, allowStatusAction.approveValue)}
                        className="rounded bg-emerald-500/20 px-2 py-0.5 text-[10px] font-medium text-emerald-200 hover:bg-emerald-500/30"
                      >
                        Approve
                      </button>
                      <button
                        type="button"
                        onClick={() => void updateRowStatus(row.id as string, allowStatusAction.rejectValue)}
                        className="rounded bg-red-500/20 px-2 py-0.5 text-[10px] font-medium text-red-200 hover:bg-red-500/30"
                      >
                        Reject
                      </button>
                    </td>
                  )}
                </tr>
              ))
            )}
          </tbody>
        </table>
      </div>
    </div>
  );
}

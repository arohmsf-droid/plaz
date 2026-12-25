'use client';

import { useCallback, useEffect, useState } from 'react';
import { Power, ShieldAlert, ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  isSupabaseConfigured,
  partnerSetAvailability,
} from '@plaz/api';

interface OwnPartnerStatus {
  id: string;
  partner_code: string;
  status: string;
  is_available: boolean;
  review_note: string | null;
}

export function PartnerAvailabilityBanner() {
  const [partner, setPartner] = useState<OwnPartnerStatus | null>(null);
  const [loading, setLoading] = useState(true);
  const [signedIn, setSignedIn] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [schemaNotice, setSchemaNotice] = useState<string | null>(null);

  const load = useCallback(async () => {
    if (!isSupabaseConfigured()) {
      setLoading(false);
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) {
      setError('Supabase client unavailable.');
      setLoading(false);
      return;
    }
    setLoading(true);
    setError(null);
    setSchemaNotice(null);
    const { data: userData, error: authErr } = await supabase.auth.getUser();
    if (authErr || !userData.user) {
      setSignedIn(false);
      if (authErr) setError(authErr.message);
      setLoading(false);
      return;
    }
    setSignedIn(true);
    const { data, error: qErr } = await supabase
      .from('delivery_partners')
      .select('id,partner_code,status,is_available,review_note')
      .eq('user_id', userData.user.id)
      .maybeSingle();
    if (qErr) {
      if (/review_note|does not exist|schema cache/i.test(qErr.message)) {
        setSchemaNotice(
          'Availability details require the latest delivery partner schema migration (00043+). Contact operations if this persists.',
        );
      } else {
        setError(qErr.message);
      }
      setPartner(null);
    } else {
      setPartner((data as OwnPartnerStatus | null) ?? null);
    }
    setLoading(false);
  }, []);

  useEffect(() => {
    void load();
  }, [load]);

  async function toggleAvailability() {
    if (!partner) return;
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    setBusy(true);
    setError(null);
    const res = await partnerSetAvailability(supabase, !partner.is_available);
    setBusy(false);
    if (res.error) {
      setError(res.error);
      return;
    }
    await load();
  }

  if (loading) {
    return (
      <div className="plaz-panel p-4 text-xs text-slate-400">
        Checking partner availability status...
      </div>
    );
  }

  if (schemaNotice || (error && !partner)) {
    return (
      <div className="plaz-panel flex items-start gap-2 border-amber-400/30 bg-amber-500/10 p-4 text-xs text-amber-100">
        <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0 text-amber-300" />
        <div>{schemaNotice ?? `Unable to load partner availability: ${error}`}</div>
      </div>
    );
  }

  if (!signedIn || !partner) {
    return (
      <div className="plaz-panel flex items-center justify-between gap-3 p-4 text-xs text-slate-300">
        <span>
          {signedIn
            ? 'No delivery partner profile is linked to this account yet.'
            : 'Sign in with a delivery partner account to manage availability.'}
        </span>
        {signedIn && (
          <a href="/register" className="text-amber-300 underline hover:text-amber-200">
            Complete Registration
          </a>
        )}
      </div>
    );
  }

  const isActive = partner.status === 'active';

  return (
    <div className="plaz-panel flex flex-wrap items-center justify-between gap-3 p-4 text-xs">
      <div className="space-y-0.5">
        <div className="flex flex-wrap items-center gap-2">
          {isActive ? (
            <ShieldCheck className="h-4 w-4 text-emerald-400" />
          ) : (
            <ShieldAlert className="h-4 w-4 text-amber-400" />
          )}
          <span className="font-semibold text-white">{partner.partner_code}</span>
          <span className="rounded border border-white/15 px-2 py-0.5 text-[10px] text-slate-200">
            Account: {partner.status}
          </span>
          <span
            className={`rounded border px-2 py-0.5 text-[10px] ${
              partner.is_available
                ? 'border-emerald-400/30 bg-emerald-500/15 text-emerald-200'
                : 'border-white/15 bg-white/5 text-slate-300'
            }`}
          >
            {partner.is_available ? 'Online — eligible for assignments' : 'Offline'}
          </span>
        </div>
        {!isActive && (
          <div className="text-[11px] text-amber-200">
            Your account is <strong>{partner.status}</strong>. Only approved active partners can go
            online or receive shipments.
            {partner.review_note ? ` Note: ${partner.review_note}` : ''}
          </div>
        )}
        {error && <div className="text-[11px] text-rose-200">{error}</div>}
      </div>
      <button
        type="button"
        disabled={busy || (!partner.is_available && !isActive)}
        onClick={() => void toggleAvailability()}
        className={`inline-flex items-center gap-1.5 rounded-lg px-3 py-1.5 font-semibold text-white disabled:cursor-not-allowed disabled:opacity-40 ${
          partner.is_available ? 'bg-slate-600 hover:bg-slate-500' : 'bg-emerald-600 hover:bg-emerald-500'
        }`}
      >
        <Power className="h-3.5 w-3.5" />
        {busy ? 'Updating...' : partner.is_available ? 'Go Offline' : 'Go Online'}
      </button>
    </div>
  );
}

'use client';

import { useEffect, useState } from 'react';
import { Download, Eye, ShieldCheck } from 'lucide-react';
import {
  createBrowserSupabaseClient,
  fetchPublicSellerBySlug,
  getPublicDisclosures,
  isSupabaseConfigured,
  requestSignedMediaUrl,
  type PublicDisclosureItem,
} from '@plaz/api';

type DisclosureItem = PublicDisclosureItem;

interface VerificationCentreProps {
  productId?: string;
  sellerSlug?: string;
}

export function VerificationCentre({ productId, sellerSlug }: VerificationCentreProps) {
  const [items, setItems] = useState<DisclosureItem[]>([]);
  const [msg, setMsg] = useState<string | null>(null);
  const [error, setError] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);
  const [configured, setConfigured] = useState(false);

  useEffect(() => {
    async function load() {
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
      let targetSellerId: string | null = null;
      if (!productId && sellerSlug) {
        // Uses public_seller_profiles view (00018) instead of restricted raw public.sellers
        const sellerRes = await fetchPublicSellerBySlug(supabase, sellerSlug);
        if (sellerRes.error) {
          setError(sellerRes.error);
          setLoading(false);
          return;
        }
        if (!sellerRes.data) {
          setItems([]);
          setLoading(false);
          return;
        }
        targetSellerId = sellerRes.data.id;
      }

      const discRes = await getPublicDisclosures(supabase, {
        productId: productId ?? null,
        sellerId: targetSellerId,
      });
      if (discRes.error) {
        setError(discRes.error);
        setItems([]);
      } else {
        setItems(discRes.data ?? []);
      }
      setLoading(false);
    }
    void load();
  }, [productId, sellerSlug]);

  async function openDisclosure(id: string, download: boolean) {
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const res = await requestSignedMediaUrl({
      supabase,
      targetType: 'customer_disclosure',
      targetId: id,
      download,
    });
    if (!res.url) {
      setMsg(res.error ?? 'Document is no longer available.');
      return;
    }
    window.open(res.url, '_blank', 'noopener,noreferrer');
    setMsg(`Secure link issued (valid ${res.expiresInSeconds}s). Status: ${res.displayStatus}.`);
  }

  return (
    <section className="plaz-panel space-y-4 p-5">
      <div className="flex items-center gap-2 text-sm font-semibold text-white">
        <ShieldCheck className="h-4 w-4 text-emerald-400" />
        <span>Verification &amp; Transparency Centre</span>
      </div>
      <p className="text-xs text-slate-400">
        Only redacted, malware-scanned, admin-approved disclosure copies are shown here. PAN,
        Aadhaar/ID, bank details, and private original documents are never exposed.
      </p>

      {msg && <div className="rounded border border-sky-400/30 bg-sky-500/10 p-2.5 text-xs text-sky-100">{msg}</div>}
      {error && <div className="rounded border border-rose-400/30 bg-rose-500/10 p-2.5 text-xs text-rose-100">{error}</div>}

      {!configured ? (
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs text-slate-300">
          Live approved disclosures appear automatically once migrations 00017–00025 are applied on
          Supabase Cloud and reviewers publish redacted certificates/reports.
        </div>
      ) : loading ? (
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs text-slate-400">
          Loading published verification disclosures...
        </div>
      ) : items.length === 0 ? (
        <div className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs text-slate-400">
          No published verification disclosures are currently attached to this listing.
        </div>
      ) : (
        <div className="grid gap-3 md:grid-cols-2">
          {items.map((item) => (
            <div key={item.id} className="rounded-lg border border-white/10 bg-plaz-navy-950/60 p-4 text-xs">
              <div className="flex items-start justify-between gap-2">
                <div className="font-semibold text-white">{item.display_title}</div>
                <span
                  className={
                    item.display_status === 'published'
                      ? 'rounded bg-emerald-500/20 px-2 py-0.5 text-[10px] font-medium text-emerald-200'
                      : 'rounded bg-amber-500/20 px-2 py-0.5 text-[10px] font-medium text-amber-200'
                  }
                >
                  {item.display_status === 'published' ? 'Verified / Current' : item.display_status}
                </span>
              </div>
              <div className="mt-2 space-y-1 text-[11px] text-slate-300">
                <div>Type: {item.document_type} (v{item.version})</div>
                {item.issuing_authority && <div>Authority / Lab: {item.issuing_authority}</div>}
                {item.safe_reference_number && <div>Ref: {item.safe_reference_number}</div>}
                {item.issue_date && <div>Issued: {item.issue_date}</div>}
                {item.testing_date && <div>Tested: {item.testing_date}</div>}
                {item.expiry_date && <div>Expires: {item.expiry_date}</div>}
              </div>
              <p className="mt-2 text-[11px] text-slate-400">{item.scope_disclaimer}</p>
              <div className="mt-3 flex gap-2">
                <button
                  type="button"
                  onClick={() => void openDisclosure(item.id, false)}
                  className="inline-flex items-center gap-1 rounded bg-blue-600 px-2.5 py-1 text-[11px] font-medium text-white hover:bg-blue-500"
                >
                  <Eye className="h-3 w-3" /> View
                </button>
                <button
                  type="button"
                  onClick={() => void openDisclosure(item.id, true)}
                  className="inline-flex items-center gap-1 rounded border border-white/15 bg-white/5 px-2.5 py-1 text-[11px] text-slate-200 hover:bg-white/10"
                >
                  <Download className="h-3 w-3" /> Download
                </button>
              </div>
            </div>
          ))}
        </div>
      )}
    </section>
  );
}

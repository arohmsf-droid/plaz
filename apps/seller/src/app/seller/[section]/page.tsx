'use client';

import { useState, type FormEvent } from 'react';
import { FileUp, PackagePlus, ShieldCheck } from 'lucide-react';
import { useParams } from 'next/navigation';
import { createBrowserSupabaseClient, isSupabaseConfigured } from '@plaz/api';

const SECTION_META: Record<string, { title: string; desc: string; tables: string[] }> = {
  profile: {
    title: 'Business Profile',
    desc: 'Legal entity, FSSAI, GSTIN, origin hub address, and masked bank payout reference.',
    tables: ['sellers'],
  },
  kyc: {
    title: 'KYC & Compliance Documents',
    desc: 'Upload PDFs/images directly to private bucket `seller-kyc-docs`. Approval is strictly controlled by PLAZ compliance staff.',
    tables: ['seller_documents', 'seller_verifications'],
  },
  products: {
    title: 'Products & Pricing',
    desc: 'Create products with SKU, unit weight, cold-chain flag, and pre-order/batch/subscription eligibility.',
    tables: ['products', 'product_images', 'product_categories'],
  },
  inventory: {
    title: 'Inventory & Batches',
    desc: 'Track stock levels, low-stock thresholds, manufactured/harvest dates, and batch expiry windows.',
    tables: ['inventory', 'product_batches'],
  },
  orders: {
    title: 'Orders & Origin Hub Drop-off',
    desc: 'Prepare incoming orders and confirm drop-off at your designated PLAZ collection hub.',
    tables: ['order_items', 'logistics_shipments'],
  },
  batches: {
    title: 'Pre-Orders & Demand-Aggregated Batches',
    desc: 'Configure minimum batch order quantities and pre-order windows for perishable production runs.',
    tables: ['product_batches', 'orders'],
  },
  subscriptions: {
    title: 'Subscription Products',
    desc: 'Enable recurring daily/weekly/monthly deliveries for milk, dairy, produce, and pantry items.',
    tables: ['products', 'subscriptions', 'subscription_orders'],
  },
  verification: {
    title: 'Verification Status & Lab Reports',
    desc: 'View awarded evidence-backed badges, upcoming document expiries, and upload accredited lab reports.',
    tables: ['awarded_verification_badges', 'lab_reports', 'quality_inspections'],
  },
  earnings: {
    title: 'Sales Reports & Settlement Statements',
    desc: 'Transparent reconciliation ledger of gross sales, commissions, fees, delivery share, refunds, and payouts.',
    tables: ['seller_settlements', 'financial_ledger_entries'],
  },
};

export default function SellerSectionPage() {
  const params = useParams<{ section: string }>();
  const slug = params.section ?? 'profile';
  const meta = SECTION_META[slug] ?? {
    title: slug,
    desc: 'Seller workspace module connected to shared Supabase backend.',
    tables: ['sellers'],
  };
  const [msg, setMsg] = useState<string | null>(null);
  const [docType, setDocType] = useState('fssai_license');
  const [docNum, setDocNum] = useState('');
  const [file, setFile] = useState<File | null>(null);

  async function handleKycUpload(e: FormEvent) {
    e.preventDefault();
    if (!file) return setMsg('Please select a PDF or image file first.');
    if (!isSupabaseConfigured()) {
      setMsg('Ready to upload! Connect Supabase Cloud in apps/seller/.env.local to store files in private bucket seller-kyc-docs.');
      return;
    }
    const supabase = createBrowserSupabaseClient();
    if (!supabase) return;
    const { data: seller } = await supabase.from('sellers').select('id').single();
    if (!seller) return setMsg('Complete Seller Onboarding first.');
    const path = `${seller.id}/${Date.now()}-${file.name}`;
    const { error: upErr } = await supabase.storage.from('seller-kyc-docs').upload(path, file);
    if (upErr) return setMsg(upErr.message);
    const { error: dbErr } = await supabase.from('seller_documents').insert({
      seller_id: seller.id,
      document_type: docType,
      document_number: docNum || null,
      storage_path: path,
      mime_type: file.type,
      file_size_bytes: file.size,
      status: 'pending',
    });
    setMsg(dbErr ? dbErr.message : 'Document uploaded privately for PLAZ compliance review.');
  }

  return (
    <div className="space-y-6">
      <div>
        <h1 className="text-2xl font-semibold text-white">{meta.title}</h1>
        <p className="mt-1 max-w-2xl text-sm text-slate-400">{meta.desc}</p>
      </div>

      {slug === 'kyc' && (
        <form onSubmit={handleKycUpload} className="plaz-panel space-y-4 p-5">
          <div className="flex items-center gap-2 text-sm font-semibold text-white">
            <FileUp className="h-4 w-4 text-emerald-400" />
            <span>Upload Private KYC / Compliance Document</span>
          </div>
          <div className="grid gap-3 sm:grid-cols-3">
            <select
              value={docType}
              onChange={(e) => setDocType(e.target.value)}
              className="rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
            >
              <option value="fssai_license">FSSAI License</option>
              <option value="gst_certificate">GST Certificate</option>
              <option value="pan">PAN Card</option>
              <option value="facility_license">Facility License</option>
              <option value="id_proof">Authorized Signatory ID</option>
            </select>
            <input
              placeholder="Document Number"
              value={docNum}
              onChange={(e) => setDocNum(e.target.value)}
              className="rounded-lg border border-white/15 bg-plaz-navy-950/70 px-3 py-2 text-xs text-white"
            />
            <input
              type="file"
              accept=".pdf,image/jpeg,image/png,image/webp"
              onChange={(e) => setFile(e.target.files?.[0] ?? null)}
              className="text-xs text-slate-300"
            />
          </div>
          <button
            type="submit"
            className="rounded-lg bg-emerald-600 px-4 py-2 text-xs font-semibold text-white hover:bg-emerald-500"
          >
            Upload to Private Storage
          </button>
          {msg && <p className="text-xs text-sky-200">{msg}</p>}
        </form>
      )}

      {slug === 'products' && (
        <div className="plaz-panel flex items-start gap-3 p-5 text-xs text-slate-300">
          <PackagePlus className="mt-0.5 h-4 w-4 shrink-0 text-emerald-400" />
          <span>
            Product publishing is gated by PLAZ approval triggers: newly created products default to{' '}
            <code className="text-sky-200">approval_status = &apos;pending&apos;</code> and{' '}
            <code className="text-sky-200">has_verified_organic_evidence = false</code>. Sellers
            cannot self-approve products or unverified organic claims.
          </span>
        </div>
      )}

      <div className="plaz-panel p-5">
        <div className="mb-2 flex items-center gap-2 text-xs font-semibold text-white">
          <ShieldCheck className="h-4 w-4 text-sky-400" />
          <span>Backed Tables (RLS Scoped to Your Seller Account)</span>
        </div>
        <div className="flex flex-wrap gap-2">
          {meta.tables.map((t) => (
            <code
              key={t}
              className="rounded border border-white/10 bg-plaz-navy-950/70 px-2.5 py-1 text-xs text-emerald-200"
            >
              public.{t}
            </code>
          ))}
        </div>
      </div>
    </div>
  );
}

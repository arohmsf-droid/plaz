import Link from 'next/link';

export default async function ProductDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return (
    <div className="plaz-panel space-y-3 p-6">
      <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
      <h1 className="text-2xl font-semibold text-white">Product Details ({id})</h1>
      <p className="text-xs text-slate-400">
        Includes verification evidence panel, batch shelf-life tracking, pre-order/batch/subscription
        toggles, and verified-purchase reviews once linked to Supabase Cloud. Organic claims are
        only shown when <code className="text-slate-200">has_verified_organic_evidence = true</code>.
      </p>
    </div>
  );
}

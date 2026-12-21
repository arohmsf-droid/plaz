import Link from 'next/link';

export default async function SellerStorefrontPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  return (
    <div className="plaz-panel space-y-3 p-6">
      <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
      <h1 className="text-2xl font-semibold text-white">Seller Storefront: {slug}</h1>
      <p className="text-xs text-slate-400">
        Displays verified seller profile, FSSAI status, awarded evidence-backed badges, and approved
        products once Supabase Cloud is linked.
      </p>
    </div>
  );
}

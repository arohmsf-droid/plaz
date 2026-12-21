import Link from 'next/link';
import { VerificationCentre } from '@/components/VerificationCentre';

export default async function SellerStorefrontPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  return (
    <div className="space-y-6">
      <div className="plaz-panel space-y-3 p-6">
        <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
        <h1 className="text-2xl font-semibold text-white">Seller Storefront: {slug}</h1>
        <p className="text-xs text-slate-400">
          Verified seller profile, FSSAI premises registration, awarded product-specific tags, and
          approved storefront details.
        </p>
      </div>
      <VerificationCentre sellerSlug={slug} />
    </div>
  );
}

import Link from 'next/link';
import { CustomerProductDetail } from '@/components/CustomerProductDetail';
import { ProductGallery } from '@/components/ProductGallery';
import { VerificationCentre } from '@/components/VerificationCentre';

export default async function ProductDetailPage({ params }: { params: Promise<{ id: string }> }) {
  const { id } = await params;
  return (
    <div className="space-y-6">
      <div className="plaz-panel space-y-4 p-6">
        <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
        <CustomerProductDetail productId={id} />
        <ProductGallery productId={id} />
        <p className="text-xs text-slate-400">
          Organic claims are shown only when <code className="text-slate-200">has_verified_organic_evidence = true</code>.
          Approved product images come exclusively from the server-promoted public CDN bucket.
        </p>
      </div>
      <VerificationCentre productId={id} />
    </div>
  );
}

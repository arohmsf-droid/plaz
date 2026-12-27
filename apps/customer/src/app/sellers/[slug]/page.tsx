import { VerificationCentre } from '@/components/VerificationCentre';
import { SellerStorefrontView } from '@/components/SellerStorefrontView';

export default async function SellerStorefrontPage({
  params,
}: {
  params: Promise<{ slug: string }>;
}) {
  const { slug } = await params;
  return (
    <div className="space-y-6">
      <SellerStorefrontView slug={slug} />
      <VerificationCentre sellerSlug={slug} />
    </div>
  );
}

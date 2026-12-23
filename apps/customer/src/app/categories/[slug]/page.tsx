import Link from 'next/link';
import { CustomerCategoryCatalog } from '@/components/CustomerCategoryCatalog';

export default async function CategoryPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const label = slug.replace(/-/g, ' ').replace(/\b\w/g, (m) => m.toUpperCase());

  return (
    <div className="space-y-6">
      <div>
        <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
        <h1 className="mt-2 text-2xl font-semibold text-white">{label}</h1>
        <p className="mt-1 text-sm text-slate-400">
          Showing approved, active products in <code className="text-slate-300">public.products</code>{' '}
          backed by PLAZ verification rules.
        </p>
      </div>
      <CustomerCategoryCatalog slug={slug} />
    </div>
  );
}

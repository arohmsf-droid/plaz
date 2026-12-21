import Link from 'next/link';
import { ShieldCheck } from 'lucide-react';

export default async function CategoryPage({ params }: { params: Promise<{ slug: string }> }) {
  const { slug } = await params;
  const label = slug.replace(/-/g, ' ').replace(/\b\w/g, (m) => m.toUpperCase());

  return (
    <div className="space-y-6">
      <div>
        <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
        <h1 className="mt-2 text-2xl font-semibold text-white">{label}</h1>
        <p className="mt-1 text-sm text-slate-400">
          Showing approved products in <code className="text-slate-300">public.products</code>{' '}
          backed by PLAZ verification rules.
        </p>
      </div>
      <div className="plaz-panel flex items-start gap-3 p-5 text-xs text-slate-300">
        <ShieldCheck className="mt-0.5 h-4 w-4 shrink-0 text-sky-400" />
        <span>
          No approved products are loaded yet. Connect Supabase Cloud in{' '}
          <code className="text-slate-200">apps/customer/.env.local</code> and approve sellers &amp;
          products via the Admin Portal.
        </span>
      </div>
    </div>
  );
}

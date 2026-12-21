import Link from 'next/link';
import { BookOpen } from 'lucide-react';

const PUBLIC_GUIDES = [
  {
    title: 'Understanding Base, Gold & Organic Product Tags',
    type: 'Article',
    body: 'Base, Gold, and Organic are product-specific tags — never seller-wide badges. Organic is a separately substantiated claim backed by valid organic certification or legally acceptable evidence; it is not automatically higher than Gold. Tags describe PLAZ checks and do not imply government endorsement.',
  },
  {
    title: 'Order-By Deadlines vs Delivery Dates',
    type: 'FAQ',
    body: 'Every fulfilment date is a separate seller offer with its own deadline and production capacity. Unused capacity never carries forward silently to the next day.',
  },
  {
    title: 'Automatic Equivalent-Seller Replacement & Consent',
    type: 'Policy',
    body: 'At checkout you choose whether PLAZ may substitute an unfulfilled item with an exact equivalent from another approved seller. PLAZ never silently downgrades tags or changes price, pack size, quantity, or fulfilment date without your explicit approval.',
  },
];

export default function CustomerKnowledgePage() {
  return (
    <div className="space-y-6">
      <div>
        <Link href="/" className="text-xs text-sky-300 hover:underline">← Back to Discover</Link>
        <div className="mt-2 flex items-center gap-2">
          <BookOpen className="h-5 w-5 text-sky-400" />
          <h1 className="text-2xl font-semibold text-white">PLAZ Knowledge &amp; Guidance Centre</h1>
        </div>
        <p className="mt-1 text-sm text-slate-400">
          Public customer guidance backed by <code className="text-slate-300">public.knowledge_articles</code>{' '}
          (confidential internal SOPs are excluded by Row Level Security).
        </p>
      </div>

      <div className="grid gap-4 md:grid-cols-3">
        {PUBLIC_GUIDES.map((g) => (
          <article key={g.title} className="plaz-panel p-5">
            <span className="rounded bg-blue-500/15 px-2 py-0.5 text-[10px] font-medium text-sky-300">
              {g.type}
            </span>
            <h2 className="mt-3 text-sm font-semibold text-white">{g.title}</h2>
            <p className="mt-2 text-xs leading-relaxed text-slate-300">{g.body}</p>
          </article>
        ))}
      </div>
    </div>
  );
}

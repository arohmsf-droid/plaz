import Link from 'next/link';

export default function CartPage() {
  return (
    <div className="plaz-panel space-y-4 p-6">
      <h1 className="text-xl font-semibold text-white">Shopping Cart</h1>
      <p className="text-xs text-slate-400">
        Multi-seller carts are grouped by origin collection hub via <code className="text-slate-200">public.carts</code> and{' '}
        <code className="text-slate-200">public.cart_items</code>.
      </p>
      <Link
        href="/checkout"
        className="inline-flex rounded-lg bg-blue-600 px-4 py-2 text-xs font-semibold text-white hover:bg-blue-500"
      >
        Open Checkout Calculator →
      </Link>
    </div>
  );
}

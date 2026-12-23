import Link from 'next/link';
import { HelpCircle, MapPin, Package, Repeat, ShieldCheck, ShoppingCart } from 'lucide-react';
import { CustomerAuthNav } from '@/components/CustomerAuthNav';
import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: 'PLAZ — Verified Local Products Marketplace',
  description: 'Shop verified local Snacks, Dairy, Meat, and Fruits & Vegetables with transparent quality evidence.',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="plaz-dot-bg flex min-h-screen flex-col">
        <header className="sticky top-0 z-30 border-b border-white/10 bg-plaz-navy-950/85 backdrop-blur-md">
          <div className="mx-auto flex h-16 max-w-6xl items-center justify-between gap-2 overflow-hidden px-3 sm:gap-4 sm:px-6">
            <Link href="/" className="flex shrink-0 items-center gap-2">
              <div className="flex h-9 w-9 shrink-0 items-center justify-center rounded-lg bg-gradient-to-br from-blue-500 to-sky-400 text-sm font-bold text-white">
                P
              </div>
              <div className="hidden leading-tight sm:block">
                <div className="text-base font-semibold tracking-wide text-white">PLAZ</div>
                <div className="flex items-center gap-1 text-[10px] text-sky-300">
                  <ShieldCheck className="h-3 w-3" />
                  <span>Verified Local Marketplace</span>
                </div>
              </div>
            </Link>

            <nav className="hidden items-center gap-4 text-xs font-medium text-slate-300 lg:flex">
              <Link href="/" className="whitespace-nowrap hover:text-white">Discover</Link>
              <Link href="/orders" className="inline-flex items-center gap-1 whitespace-nowrap hover:text-white">
                <Package className="h-3.5 w-3.5" /> Orders
              </Link>
              <Link href="/subscriptions" className="inline-flex items-center gap-1 whitespace-nowrap hover:text-white">
                <Repeat className="h-3.5 w-3.5" /> Subscriptions
              </Link>
              <Link href="/addresses" className="inline-flex items-center gap-1 whitespace-nowrap hover:text-white">
                <MapPin className="h-3.5 w-3.5" /> Addresses
              </Link>
              <Link href="/support" className="inline-flex items-center gap-1 whitespace-nowrap hover:text-white">
                <HelpCircle className="h-3.5 w-3.5" /> Support
              </Link>
              <Link href="/knowledge" className="whitespace-nowrap hover:text-white">
                Guidance
              </Link>
            </nav>

            <div className="flex min-w-0 items-center gap-2">
              <Link
                href="/cart"
                className="inline-flex shrink-0 items-center gap-1.5 rounded-lg border border-white/10 bg-white/5 px-2.5 py-1.5 text-xs font-medium text-slate-100 hover:bg-white/10 sm:px-3"
              >
                <ShoppingCart className="h-3.5 w-3.5" />
                <span className="hidden sm:inline">Cart</span>
              </Link>
              <CustomerAuthNav />
            </div>
          </div>
        </header>

        <main className="mx-auto w-full max-w-6xl flex-1 px-4 py-8 sm:px-6">{children}</main>

        <footer className="border-t border-white/10 bg-plaz-navy-950/80 py-6 text-center text-[11px] text-slate-500">
          PLAZ Verified Local Products Marketplace • Payments via regulated gateways only (no stored-value wallet)
        </footer>
      </body>
    </html>
  );
}

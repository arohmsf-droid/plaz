import type { Metadata } from 'next';
import Link from 'next/link';
import { Bike, CheckSquare, IndianRupee, QrCode, ShieldAlert, Warehouse } from 'lucide-react';
import { NotificationBell } from '@/components/NotificationBell';
import { PartnerSignOutButton } from '@/components/PartnerSignOutButton';
import './globals.css';

export const metadata: Metadata = {
  title: 'PLAZ Delivery Partner Web App',
  description: 'Responsive web portal for assigned pickups, hub custody scans, manifests, POD & earnings.',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="plaz-dot-bg flex min-h-screen flex-col">
        <header className="sticky top-0 z-20 border-b border-white/10 bg-plaz-navy-950/85 backdrop-blur-md">
          <div className="mx-auto flex h-16 max-w-5xl items-center justify-between px-4">
            <Link href="/" className="flex items-center gap-2.5">
              <div className="flex h-9 w-9 items-center justify-center rounded-lg bg-gradient-to-br from-amber-500 to-orange-500 text-sm font-bold text-white">
                P
              </div>
              <div className="leading-tight">
                <div className="text-base font-semibold text-white">PLAZ Partner</div>
                <div className="text-[10px] text-amber-300">Delivery &amp; Custody Web App</div>
              </div>
            </Link>
            <nav className="hidden items-center gap-4 text-xs text-slate-300 sm:flex">
              <Link href="/" className="inline-flex items-center gap-1 hover:text-white">
                <Bike className="h-3.5 w-3.5" /> Tasks
              </Link>
              <Link href="/scan" className="inline-flex items-center gap-1 hover:text-white">
                <QrCode className="h-3.5 w-3.5" /> Custody Scan
              </Link>
              <Link href="/hubs" className="inline-flex items-center gap-1 hover:text-white">
                <Warehouse className="h-3.5 w-3.5" /> Hub Receiving
              </Link>
              <Link href="/pod" className="inline-flex items-center gap-1 hover:text-white">
                <CheckSquare className="h-3.5 w-3.5" /> POD
              </Link>
              <Link href="/earnings" className="inline-flex items-center gap-1 hover:text-white">
                <IndianRupee className="h-3.5 w-3.5" /> Earnings
              </Link>
              <Link href="/incidents" className="inline-flex items-center gap-1 hover:text-white">
                <ShieldAlert className="h-3.5 w-3.5" /> Incidents
              </Link>
            </nav>
            <div className="flex items-center gap-2">
              <NotificationBell />
              <PartnerSignOutButton />
            </div>
          </div>
        </header>
        <main className="mx-auto w-full max-w-5xl flex-1 px-4 py-6">{children}</main>
      </body>
    </html>
  );
}

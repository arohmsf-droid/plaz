import type { Metadata } from 'next';
import { PartnerHeader } from '@/components/PartnerHeader';
import './globals.css';

export const metadata: Metadata = {
  title: 'PLAZ Delivery Partner Web App',
  description: 'Responsive web portal for assigned pickups, hub custody scans, manifests, POD & earnings.',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="plaz-dot-bg flex min-h-screen flex-col">
        <PartnerHeader />
        <main className="mx-auto w-full max-w-5xl flex-1 px-4 py-6">{children}</main>
      </body>
    </html>
  );
}

import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: 'PLAZ Seller Portal',
  description: 'Verified seller onboarding, KYC, catalog, inventory, hub pickup, and settlement portal.',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="plaz-dot-bg min-h-screen">{children}</body>
    </html>
  );
}

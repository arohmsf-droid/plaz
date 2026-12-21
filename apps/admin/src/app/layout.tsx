import type { Metadata } from 'next';
import './globals.css';

export const metadata: Metadata = {
  title: 'PLAZ Admin Portal',
  description:
    'Central marketplace operations, quality verification, logistics, and settlement management for PLAZ.',
};

export default function RootLayout({ children }: { children: React.ReactNode }) {
  return (
    <html lang="en">
      <body className="plaz-dot-bg min-h-screen">{children}</body>
    </html>
  );
}

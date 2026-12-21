import type { NextConfig } from 'next';

const nextConfig: NextConfig = {
  reactStrictMode: true,
  devIndicators: { position: 'bottom-right' },
  transpilePackages: ['@plaz/api', '@plaz/business-logic', '@plaz/types', '@plaz/ui', '@plaz/validation'],
};

export default nextConfig;

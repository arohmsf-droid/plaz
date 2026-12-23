import { defineConfig } from 'vitest/config';

export default defineConfig({
  test: {
    environment: 'node',
    include: [
      'packages/**/__tests__/**/*.test.ts',
      'apps/**/__tests__/**/*.test.ts',
      'supabase/functions/**/__tests__/**/*.test.ts',
      'tools/**/__tests__/**/*.test.ts',
    ],
  },
});

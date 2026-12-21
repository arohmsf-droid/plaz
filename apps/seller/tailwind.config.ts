import type { Config } from 'tailwindcss';

const config: Config = {
  content: ['./src/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: {
        plaz: {
          navy: { 950: '#061121', 900: '#0B1F3A', 850: '#0F2747', 800: '#133159' },
        },
      },
    },
  },
  plugins: [],
};

export default config;

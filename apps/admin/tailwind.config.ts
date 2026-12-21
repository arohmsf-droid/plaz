import type { Config } from 'tailwindcss';

const config: Config = {
  content: ['./src/**/*.{ts,tsx}'],
  theme: {
    extend: {
      colors: {
        plaz: {
          navy: {
            950: '#061121',
            900: '#0B1F3A',
            850: '#0F2747',
            800: '#133159',
            700: '#1B4375',
            600: '#245694',
          },
          accent: {
            500: '#2563EB',
            400: '#3B82F6',
            sky: '#38BDF8',
          },
        },
      },
      fontFamily: {
        sans: [
          'ui-sans-serif',
          'system-ui',
          '-apple-system',
          'Segoe UI',
          'Roboto',
          'Helvetica Neue',
          'Arial',
          'sans-serif',
        ],
      },
      boxShadow: {
        card: '0 10px 30px -12px rgba(2, 8, 23, 0.55)',
      },
    },
  },
  plugins: [],
};

export default config;

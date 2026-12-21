/**
 * Shared PLAZ design tokens consumed across web (Next.js) and mobile (Expo).
 * Dark-blue enterprise aesthetic with subtle dotted surface and crisp white/neutral typography.
 */
export const plazThemeTokens = {
  brand: {
    navy950: '#061121',
    navy900: '#0B1F3A',
    navy850: '#0F2747',
    navy800: '#133159',
    navy700: '#1B4375',
    blue500: '#2563EB',
    blue400: '#3B82F6',
    sky400: '#38BDF8',
  },
  neutral: {
    white: '#FFFFFF',
    slate50: '#F8FAFC',
    slate200: '#E2E8F0',
    slate300: '#CBD5E1',
    slate400: '#94A3B8',
    slate500: '#64748B',
    slate700: '#334155',
    slate800: '#1E293B',
  },
  semantic: {
    success: '#10B981',
    warning: '#F59E0B',
    danger: '#EF4444',
    info: '#38BDF8',
  },
  radii: {
    sm: 6,
    md: 10,
    lg: 14,
    xl: 18,
  },
} as const;

export type PlazThemeTokens = typeof plazThemeTokens;

export const DEV_PREVIEW_COOKIE = 'plaz_dev_preview';

/**
 * Dev-only read-only UI preview shell is strictly forbidden in production builds.
 */
export function isDevPreviewAllowed(): boolean {
  if (process.env.NODE_ENV === 'production') {
    return false;
  }
  return process.env.NEXT_PUBLIC_ENABLE_DEV_PREVIEW !== 'false';
}

import { describe, expect, it } from 'vitest';
import { getCorsHeaders } from '../_shared/cors';
import { createSlidingWindowRateLimiter } from '../_shared/rate-limit';

describe('F12.46C4 Edge Function CORS allowlist & rate limiter', () => {
  it('enforces ALLOWED_ORIGINS allowlist when configured and allows wildcard fallback when unset', () => {
    const allowedReq = new Request('http://local/fn', {
      headers: { origin: 'https://plaz-admin-staging.vercel.app' },
    });
    const blockedReq = new Request('http://local/fn', {
      headers: { origin: 'https://evil.example.com' },
    });
    const env = 'https://plaz-admin-staging.vercel.app,https://plaz-customer-staging.vercel.app';

    expect(getCorsHeaders(allowedReq, env)['Access-Control-Allow-Origin']).toBe(
      'https://plaz-admin-staging.vercel.app',
    );
    expect(getCorsHeaders(blockedReq, env)['Access-Control-Allow-Origin']).toBe(
      'https://plaz-admin-staging.vercel.app',
    );
    expect(getCorsHeaders(blockedReq, env).Vary).toBe('Origin');
    expect(getCorsHeaders(allowedReq, '')['Access-Control-Allow-Origin']).toBe('*');
  });

  it('enforces sliding-window rate limits cleanly and resets after window expires', () => {
    const limiter = createSlidingWindowRateLimiter(2, 10_000);
    expect(limiter.check('user-1', 1000)).toEqual({ allowed: true, remaining: 1, retryAfterSeconds: 0 });
    expect(limiter.check('user-1', 2000)).toEqual({ allowed: true, remaining: 0, retryAfterSeconds: 0 });

    const blocked = limiter.check('user-1', 3000);
    expect(blocked.allowed).toBe(false);
    expect(blocked.retryAfterSeconds).toBeGreaterThanOrEqual(1);

    // Different key unaffected
    expect(limiter.check('user-2', 3000).allowed).toBe(true);
    // Window elapsed
    expect(limiter.check('user-1', 12_000).allowed).toBe(true);
  });
});

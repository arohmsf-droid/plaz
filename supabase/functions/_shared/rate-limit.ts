// =============================================================================
// Lightweight sliding-window rate limiter helper for Edge Functions (F12.46C4).
// Suitable for per-isolate burst protection (complement with gateway/DB limits).
// =============================================================================
export interface RateLimitResult {
  allowed: boolean;
  remaining: number;
  retryAfterSeconds: number;
}

export function createSlidingWindowRateLimiter(maxRequests: number, windowMs: number) {
  const hits = new Map<string, number[]>();
  return {
    check(key: string, nowMs = Date.now()): RateLimitResult {
      const normalized = (key || 'anonymous').trim().slice(0, 128);
      const cutoff = nowMs - windowMs;
      const prev = (hits.get(normalized) ?? []).filter((ts) => ts > cutoff);
      if (prev.length >= maxRequests) {
        const oldest = prev[0] ?? nowMs;
        const retryAfterSeconds = Math.max(1, Math.ceil((oldest + windowMs - nowMs) / 1000));
        hits.set(normalized, prev);
        return { allowed: false, remaining: 0, retryAfterSeconds };
      }
      prev.push(nowMs);
      hits.set(normalized, prev);
      return {
        allowed: true,
        remaining: Math.max(0, maxRequests - prev.length),
        retryAfterSeconds: 0,
      };
    },
    reset() {
      hits.clear();
    },
  };
}

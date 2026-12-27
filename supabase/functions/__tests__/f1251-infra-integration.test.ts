import { readFileSync } from 'node:fs';
import { resolve } from 'node:path';
import { describe, expect, it, vi } from 'vitest';
import { resolveNotificationAdapter } from '../_shared/notification-adapters';

function makeEnv(values: Record<string, string | undefined>) {
  return (key: string) => values[key];
}

describe('F12.51 infrastructure integration fixes', () => {
  describe('ResendEmailAdapter', () => {
    it('stays disabled when NOTIFICATIONS_LIVE_ENABLED is not true', async () => {
      const fetchMock = vi.fn();
      const adapter = resolveNotificationAdapter(
        'email',
        makeEnv({
          EMAIL_PROVIDER: 'resend',
          EMAIL_PROVIDER_API_KEY: 're_test_dummy',
          EMAIL_FROM_ADDRESS: 'PLAZ Staging <onboarding@resend.dev>',
          NOTIFICATIONS_LIVE_ENABLED: 'false',
        }),
        fetchMock,
      );
      const res = await adapter.send({
        channel: 'email',
        to: 'plazsolutions@gmail.com',
        subject: 'Test',
        message: 'Hello',
        idempotencyKey: 'k1',
      });
      expect(res.status).toBe('disabled');
      expect(fetchMock).not.toHaveBeenCalled();
    });

    it('stays disabled when EMAIL_FROM_ADDRESS is missing for resend', async () => {
      const fetchMock = vi.fn();
      const adapter = resolveNotificationAdapter(
        'email',
        makeEnv({
          EMAIL_PROVIDER: 'resend',
          EMAIL_PROVIDER_API_KEY: 're_test_dummy',
          NOTIFICATIONS_LIVE_ENABLED: 'true',
        }),
        fetchMock,
      );
      const res = await adapter.send({
        channel: 'email',
        to: 'plazsolutions@gmail.com',
        subject: 'Test',
        message: 'Hello',
        idempotencyKey: 'k2',
      });
      expect(res.status).toBe('disabled');
      expect(res.error).toContain('EMAIL_FROM_ADDRESS');
      expect(fetchMock).not.toHaveBeenCalled();
    });

    it('sends Resend REST payload with Idempotency-Key and returns sent status', async () => {
      const fetchMock = vi.fn(async () =>
        new Response(JSON.stringify({ id: 'email_123' }), {
          status: 200,
          headers: { 'Content-Type': 'application/json' },
        }),
      );
      const adapter = resolveNotificationAdapter(
        'email',
        makeEnv({
          EMAIL_PROVIDER: 'resend',
          EMAIL_PROVIDER_API_KEY: 're_test_dummy',
          EMAIL_FROM_ADDRESS: 'PLAZ Staging <onboarding@resend.dev>',
          NOTIFICATIONS_LIVE_ENABLED: 'true',
        }),
        fetchMock,
      );
      const res = await adapter.send({
        channel: 'email',
        to: 'plazsolutions@gmail.com',
        subject: 'Staging Verification',
        message: 'Body text',
        idempotencyKey: 'idem-abc',
      });
      expect(res).toEqual({
        ok: true,
        status: 'sent',
        provider: 'resend',
        externalId: 'email_123',
        retryable: false,
      });
      expect(fetchMock).toHaveBeenCalledTimes(1);
      const [url, init] = fetchMock.mock.calls[0] as [string, RequestInit];
      expect(url).toBe('https://api.resend.com/emails');
      expect((init.headers as Record<string, string>)['Idempotency-Key']).toBe('idem-abc');
      expect(JSON.parse(String(init.body))).toEqual({
        from: 'PLAZ Staging <onboarding@resend.dev>',
        to: ['plazsolutions@gmail.com'],
        subject: 'Staging Verification',
        text: 'Body text',
      });
    });

    it('marks HTTP 429/5xx as retryable and HTTP 422 as non-retryable', async () => {
      const adapter429 = resolveNotificationAdapter(
        'email',
        makeEnv({
          EMAIL_PROVIDER: 'resend',
          EMAIL_PROVIDER_API_KEY: 're_test_dummy',
          EMAIL_FROM_ADDRESS: 'onboarding@resend.dev',
          NOTIFICATIONS_LIVE_ENABLED: 'true',
        }),
        async () => new Response('rate limit', { status: 429 }),
      );
      const r429 = await adapter429.send({
        channel: 'email',
        to: 'plazsolutions@gmail.com',
        message: 'Hi',
        idempotencyKey: 'k429',
      });
      expect(r429.status).toBe('failed');
      expect(r429.retryable).toBe(true);

      const adapter422 = resolveNotificationAdapter(
        'email',
        makeEnv({
          EMAIL_PROVIDER: 'resend',
          EMAIL_PROVIDER_API_KEY: 're_test_dummy',
          EMAIL_FROM_ADDRESS: 'onboarding@resend.dev',
          NOTIFICATIONS_LIVE_ENABLED: 'true',
        }),
        async () => new Response('bad payload', { status: 422 }),
      );
      const r422 = await adapter422.send({
        channel: 'email',
        to: 'plazsolutions@gmail.com',
        message: 'Hi',
        idempotencyKey: 'k422',
      });
      expect(r422.status).toBe('failed');
      expect(r422.retryable).toBe(false);
    });
  });

  describe('media-rescan-worker adapter contract', () => {
    it('calls scanner.scan with 2 args and reads result.error', () => {
      const src = readFileSync(
        resolve(process.cwd(), 'supabase/functions/media-rescan-worker/index.ts'),
        'utf8',
      );
      expect(src).toContain("scanner.scan(bytes, blob.type || 'application/octet-stream')");
      expect(src).not.toContain("scanner.scan(bytes, blob.type || 'application/octet-stream', path)");
      expect(src).toContain('result.error ??');
      expect(src).not.toContain('result.reason');
    });
  });

  describe('ClamAV hosting compatibility', () => {
    it('uses start.sh readiness loop, periodic freshclam, and does not expose 3310', () => {
      const dockerfile = readFileSync(
        resolve(process.cwd(), 'services/clamav-scanner/Dockerfile'),
        'utf8',
      );
      const startSh = readFileSync(
        resolve(process.cwd(), 'services/clamav-scanner/start.sh'),
        'utf8',
      );
      expect(dockerfile).toContain('COPY start.sh /app/start.sh');
      expect(dockerfile).toContain('CMD ["/app/start.sh"]');
      expect(dockerfile).not.toContain('sleep 3');
      expect(dockerfile).not.toContain('EXPOSE 3310');
      expect(dockerfile).toContain('--start-period=60s');
      expect(startSh).toContain('FRESHCLAM_INTERVAL_SECONDS');
      expect(startSh).toContain('zPING');
      expect(startSh).toContain('exec node /app/server.mjs');
    });
  });
});

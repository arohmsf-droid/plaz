// =============================================================================
// Provider-Independent Notification Adapters (Email, SMS, Push)
// Configuration-driven selection with safe-by-default disabled state.
// NEVER invents credentials or performs live sending unless explicitly enabled
// via `NOTIFICATIONS_LIVE_ENABLED=true` AND a configured provider + API key.
// =============================================================================
import type { EnvReader } from './types.ts';

export type NotificationChannel = 'email' | 'sms' | 'push';

export interface NotificationMessage {
  channel: NotificationChannel;
  to: string;
  subject?: string;
  message: string;
  idempotencyKey: string;
  metadata?: Record<string, unknown>;
}

export interface DeliveryResult {
  ok: boolean;
  status: 'sent' | 'disabled' | 'failed';
  provider: string;
  externalId?: string;
  retryable: boolean;
  error?: string;
}

export interface NotificationAdapter {
  readonly channel: NotificationChannel;
  readonly provider: string;
  send(msg: NotificationMessage): Promise<DeliveryResult>;
}

export type FetchLike = (input: string | URL, init?: RequestInit) => Promise<Response>;

const CHANNEL_ENV_MAP: Record<
  NotificationChannel,
  { providerKey: string; apiKey: string; webhookUrlKey: string; senderKey: string }
> = {
  email: {
    providerKey: 'EMAIL_PROVIDER',
    apiKey: 'EMAIL_PROVIDER_API_KEY',
    webhookUrlKey: 'EMAIL_PROVIDER_WEBHOOK_URL',
    senderKey: 'EMAIL_FROM_ADDRESS',
  },
  sms: {
    providerKey: 'SMS_PROVIDER',
    apiKey: 'SMS_OTP_PROVIDER_API_KEY',
    webhookUrlKey: 'SMS_PROVIDER_WEBHOOK_URL',
    senderKey: 'SMS_SENDER_ID',
  },
  push: {
    providerKey: 'PUSH_PROVIDER',
    apiKey: 'PUSH_NOTIFICATION_SERVER_KEY',
    webhookUrlKey: 'PUSH_PROVIDER_WEBHOOK_URL',
    senderKey: 'PUSH_APP_ID',
  },
};

export function maskRecipient(channel: NotificationChannel, to: string): string {
  const trimmed = to.trim();
  if (!trimmed) return '***';
  if (channel === 'email') {
    const [local, domain] = trimmed.split('@');
    if (!domain) return '***';
    return `${local.slice(0, 1)}***@${domain}`;
  }
  if (channel === 'sms') {
    return trimmed.length <= 4 ? '***' : `***${trimmed.slice(-4)}`;
  }
  return trimmed.length <= 6 ? '***' : `${trimmed.slice(0, 3)}***${trimmed.slice(-3)}`;
}

class DisabledAdapter implements NotificationAdapter {
  constructor(
    public readonly channel: NotificationChannel,
    public readonly provider: string,
    private readonly reason: string,
  ) {}

  async send(): Promise<DeliveryResult> {
    return {
      ok: false,
      status: 'disabled',
      provider: this.provider,
      retryable: false,
      error: this.reason,
    };
  }
}

class WebhookNotificationAdapter implements NotificationAdapter {
  constructor(
    public readonly channel: NotificationChannel,
    public readonly provider: string,
    private readonly endpointUrl: string,
    private readonly apiKey: string,
    private readonly sender: string | undefined,
    private readonly fetchImpl: FetchLike,
    private readonly timeoutMs = 10_000,
  ) {}

  async send(msg: NotificationMessage): Promise<DeliveryResult> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      const res = await this.fetchImpl(this.endpointUrl, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${this.apiKey}`,
          'Content-Type': 'application/json',
          'Idempotency-Key': msg.idempotencyKey,
        },
        body: JSON.stringify({
          channel: msg.channel,
          provider: this.provider,
          from: this.sender ?? null,
          to: msg.to,
          subject: msg.subject ?? null,
          message: msg.message,
          metadata: msg.metadata ?? {},
        }),
        signal: controller.signal,
      });

      if (!res.ok) {
        const retryable = res.status === 429 || res.status >= 500;
        return {
          ok: false,
          status: 'failed',
          provider: this.provider,
          retryable,
          error: `Provider HTTP ${res.status}`,
        };
      }

      let externalId: string | undefined;
      try {
        const data = (await res.json()) as { id?: string; messageId?: string };
        externalId = data.id ?? data.messageId;
      } catch {
        // Provider may return empty 200/202 body
      }

      return {
        ok: true,
        status: 'sent',
        provider: this.provider,
        externalId,
        retryable: false,
      };
    } catch (err) {
      return {
        ok: false,
        status: 'failed',
        provider: this.provider,
        retryable: true,
        error: err instanceof Error ? err.message : String(err),
      };
    } finally {
      clearTimeout(timer);
    }
  }
}

class ResendEmailAdapter implements NotificationAdapter {
  public readonly channel: NotificationChannel = 'email';
  public readonly provider = 'resend';

  constructor(
    private readonly apiKey: string,
    private readonly fromAddress: string,
    private readonly fetchImpl: FetchLike,
    private readonly endpointUrl = 'https://api.resend.com/emails',
    private readonly timeoutMs = 10_000,
  ) {}

  async send(msg: NotificationMessage): Promise<DeliveryResult> {
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    try {
      const res = await this.fetchImpl(this.endpointUrl, {
        method: 'POST',
        headers: {
          Authorization: `Bearer ${this.apiKey}`,
          'Content-Type': 'application/json',
          'Idempotency-Key': msg.idempotencyKey,
        },
        body: JSON.stringify({
          from: this.fromAddress,
          to: [msg.to],
          subject: msg.subject ?? 'PLAZ Notification',
          text: msg.message,
        }),
        signal: controller.signal,
      });

      if (!res.ok) {
        const retryable = res.status === 429 || res.status >= 500;
        return {
          ok: false,
          status: 'failed',
          provider: this.provider,
          retryable,
          error: `Resend HTTP ${res.status}`,
        };
      }

      let externalId: string | undefined;
      try {
        const data = (await res.json()) as { id?: string };
        externalId = data.id;
      } catch {
        // Provider may return an empty 2xx body
      }

      return {
        ok: true,
        status: 'sent',
        provider: this.provider,
        externalId,
        retryable: false,
      };
    } catch (err) {
      return {
        ok: false,
        status: 'failed',
        provider: this.provider,
        retryable: true,
        error: err instanceof Error ? err.message : String(err),
      };
    } finally {
      clearTimeout(timer);
    }
  }
}

export function resolveNotificationAdapter(
  channel: NotificationChannel,
  getEnv: EnvReader,
  fetchImpl: FetchLike = fetch,
): NotificationAdapter {
  const cfg = CHANNEL_ENV_MAP[channel];
  const configuredProvider = (getEnv(cfg.providerKey) ?? 'disabled').trim().toLowerCase();
  const apiKey = getEnv(cfg.apiKey)?.trim();
  const webhookUrl = getEnv(cfg.webhookUrlKey)?.trim();
  const sender = getEnv(cfg.senderKey)?.trim();
  const liveEnabled = getEnv('NOTIFICATIONS_LIVE_ENABLED')?.trim().toLowerCase() === 'true';

  if (configuredProvider === 'disabled' || configuredProvider === 'none' || !configuredProvider) {
    return new DisabledAdapter(channel, 'disabled', `${cfg.providerKey} not configured`);
  }

  if (!apiKey) {
    return new DisabledAdapter(channel, configuredProvider, `${cfg.apiKey} not configured`);
  }

  if (!liveEnabled) {
    return new DisabledAdapter(
      channel,
      configuredProvider,
      'NOTIFICATIONS_LIVE_ENABLED is not true; live sending disabled',
    );
  }

  if (channel === 'email' && configuredProvider === 'resend') {
    if (!sender) {
      return new DisabledAdapter(
        channel,
        configuredProvider,
        `${cfg.senderKey} not configured for provider "resend"`,
      );
    }
    return new ResendEmailAdapter(
      apiKey,
      sender,
      fetchImpl,
      webhookUrl || 'https://api.resend.com/emails',
    );
  }

  if (!webhookUrl) {
    return new DisabledAdapter(
      channel,
      configuredProvider,
      `${cfg.webhookUrlKey} not configured for provider "${configuredProvider}"`,
    );
  }

  return new WebhookNotificationAdapter(
    channel,
    configuredProvider,
    webhookUrl,
    apiKey,
    sender,
    fetchImpl,
  );
}

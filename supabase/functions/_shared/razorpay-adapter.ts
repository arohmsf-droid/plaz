// =============================================================================
// Razorpay Sandbox-Compatible Adapter (server-only).
// Uses injected fetch for local testing with zero external network calls.
// Credentials remain absent by default; live refunds are disabled in F2.
// =============================================================================
import {
  computeHmacSha256Hex,
  constantTimeEqual,
  inrToPaise,
  sanitizeWebhookPayload,
  type CreateGatewayOrderInput,
  type CreateRefundInput,
  type GatewayOrderResult,
  type GatewayPaymentStatusResult,
  type InternalPaymentState,
  type NormalizedWebhookEvent,
  type PaymentGatewayAdapter,
  type RefundResult,
} from './payment-gateway.ts';

export type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

export interface RazorpayAdapterConfig {
  keyId?: string | null;
  keySecret?: string | null;
  webhookSecret?: string | null;
  baseUrl?: string;
  timeoutMs?: number;
  fetchImpl?: FetchLike;
}

function mapRazorpayStatus(status: string | undefined): InternalPaymentState {
  switch ((status ?? '').toLowerCase()) {
    case 'created':
      return 'initiated';
    case 'authorized':
      return 'authorized';
    case 'captured':
      return 'captured';
    case 'failed':
      return 'failed';
    case 'refunded':
      return 'refunded';
    default:
      return 'unknown';
  }
}

export class RazorpayAdapter implements PaymentGatewayAdapter {
  readonly providerName = 'razorpay';
  private readonly keyId: string;
  private readonly keySecret: string;
  private readonly webhookSecret: string;
  private readonly baseUrl: string;
  private readonly timeoutMs: number;
  private readonly fetchImpl: FetchLike;

  constructor(config: RazorpayAdapterConfig) {
    this.keyId = (config.keyId ?? '').trim();
    this.keySecret = (config.keySecret ?? '').trim();
    this.webhookSecret = (config.webhookSecret ?? '').trim();
    this.baseUrl = (config.baseUrl ?? 'https://api.razorpay.com/v1').replace(/\/$/, '');
    this.timeoutMs = config.timeoutMs ?? 8000;
    this.fetchImpl = config.fetchImpl ?? ((url, init) => fetch(url, init));
  }

  get configured(): boolean {
    return Boolean(this.keyId && this.keySecret);
  }

  private assertConfigured(): void {
    if (!this.configured) {
      throw new Error('Payment gateway credentials are not configured.');
    }
  }

  private async requestJson(path: string, init: RequestInit): Promise<Record<string, unknown>> {
    this.assertConfigured();
    const controller = new AbortController();
    const timer = setTimeout(() => controller.abort(), this.timeoutMs);
    const auth = btoa(`${this.keyId}:${this.keySecret}`);
    try {
      const res = await this.fetchImpl(`${this.baseUrl}${path}`, {
        ...init,
        signal: controller.signal,
        headers: {
          Authorization: `Basic ${auth}`,
          'Content-Type': 'application/json',
          ...(init.headers ?? {}),
        },
      });
      if (!res.ok) {
        // Never leak raw provider error body to customer callers
        throw new Error(`Payment gateway request failed (HTTP ${res.status}).`);
      }
      const data = await res.json();
      if (!data || typeof data !== 'object') {
        throw new Error('Invalid payment gateway response.');
      }
      return data as Record<string, unknown>;
    } catch (err) {
      if ((err as { name?: string })?.name === 'AbortError') {
        throw new Error('Payment gateway request timed out.');
      }
      throw err;
    } finally {
      clearTimeout(timer);
    }
  }

  async createGatewayOrder(input: CreateGatewayOrderInput): Promise<GatewayOrderResult> {
    if (input.currency !== 'INR') {
      throw new Error(`Unsupported currency: ${input.currency}.`);
    }
    const amountPaise = inrToPaise(input.amountInr);
    if (amountPaise <= 0) {
      throw new Error('Gateway order amount must be greater than zero.');
    }
    const data = await this.requestJson('/orders', {
      method: 'POST',
      body: JSON.stringify({
        amount: amountPaise,
        currency: 'INR',
        receipt: input.receipt.slice(0, 40),
        notes: input.notes ?? {},
      }),
    });
    const id = typeof data.id === 'string' ? data.id : '';
    if (!id) throw new Error('Invalid gateway order response: missing order id.');
    return {
      provider: this.providerName,
      gatewayOrderId: id,
      amountPaise: typeof data.amount === 'number' ? data.amount : amountPaise,
      currency: typeof data.currency === 'string' ? data.currency.toUpperCase() : 'INR',
      status: typeof data.status === 'string' ? data.status : 'created',
    };
  }

  async fetchGatewayOrder(gatewayOrderId: string): Promise<GatewayOrderResult> {
    const data = await this.requestJson(`/orders/${encodeURIComponent(gatewayOrderId)}`, {
      method: 'GET',
    });
    const id = typeof data.id === 'string' ? data.id : '';
    if (!id) throw new Error('Invalid gateway order response: missing order id.');
    return {
      provider: this.providerName,
      gatewayOrderId: id,
      amountPaise: typeof data.amount === 'number' ? data.amount : 0,
      currency: typeof data.currency === 'string' ? data.currency.toUpperCase() : 'INR',
      status: typeof data.status === 'string' ? data.status : 'unknown',
    };
  }

  async fetchPaymentStatus(gatewayPaymentId: string): Promise<GatewayPaymentStatusResult> {
    const data = await this.requestJson(`/payments/${encodeURIComponent(gatewayPaymentId)}`, {
      method: 'GET',
    });
    const id = typeof data.id === 'string' ? data.id : '';
    if (!id) throw new Error('Invalid gateway payment response: missing payment id.');
    return {
      provider: this.providerName,
      gatewayPaymentId: id,
      gatewayOrderId: typeof data.order_id === 'string' ? data.order_id : null,
      amountPaise: typeof data.amount === 'number' ? data.amount : 0,
      currency: typeof data.currency === 'string' ? data.currency.toUpperCase() : 'INR',
      state: mapRazorpayStatus(typeof data.status === 'string' ? data.status : undefined),
      method: typeof data.method === 'string' ? data.method : null,
    };
  }

  async verifyPaymentSignature(params: {
    gatewayOrderId: string;
    gatewayPaymentId: string;
    signature: string;
  }): Promise<boolean> {
    if (!this.keySecret || !params.gatewayOrderId || !params.gatewayPaymentId || !params.signature) {
      return false;
    }
    const expected = await computeHmacSha256Hex(
      `${params.gatewayOrderId}|${params.gatewayPaymentId}`,
      this.keySecret,
    );
    return constantTimeEqual(expected, params.signature.trim());
  }

  async verifyWebhookSignature(rawBody: string, signature: string): Promise<boolean> {
    if (!this.webhookSecret || !signature) return false;
    const expected = await computeHmacSha256Hex(rawBody, this.webhookSecret);
    return constantTimeEqual(expected, signature.trim());
  }

  async createRefund(_input: CreateRefundInput): Promise<RefundResult> {
    // Refund execution remains deferred in Batch F2.
    return {
      supported: false,
      error: 'Live refund execution is disabled in Batch F2.',
    };
  }

  normalizeWebhookEvent(
    rawBody: string,
    headers?: Record<string, string | null>,
  ): NormalizedWebhookEvent {
    const parsed = JSON.parse(rawBody) as {
      event?: string;
      id?: string;
      payload?: {
        payment?: {
          entity?: {
            id?: string;
            order_id?: string;
            amount?: number;
            currency?: string;
            method?: string;
            status?: string;
          };
        };
      };
    };
    const entity = parsed.payload?.payment?.entity;
    const eventId =
      headers?.['x-razorpay-event-id']?.trim() ||
      parsed.id?.trim() ||
      `${parsed.event ?? 'unknown'}:${entity?.id ?? entity?.order_id ?? 'na'}`;

    return {
      provider: this.providerName,
      eventId,
      eventType: parsed.event ?? 'unknown',
      gatewayOrderId: entity?.order_id ?? null,
      gatewayPaymentId: entity?.id ?? null,
      amountPaise: typeof entity?.amount === 'number' ? entity.amount : null,
      currency: (entity?.currency ?? 'INR').toUpperCase(),
      method: entity?.method ?? null,
      status: entity?.status ?? 'unknown',
      sanitizedPayload: sanitizeWebhookPayload(parsed as unknown as Record<string, unknown>),
    };
  }
}

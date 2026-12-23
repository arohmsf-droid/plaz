// =============================================================================
// Provider-independent payment gateway adapter contract for PLAZ Edge Functions.
// Provider-specific field names MUST remain isolated inside adapter modules.
// =============================================================================

export type InternalPaymentState =
  | 'initiated'
  | 'authorized'
  | 'captured'
  | 'failed'
  | 'refunded'
  | 'unknown';

export interface CreateGatewayOrderInput {
  amountInr: number;
  currency: 'INR';
  receipt: string;
  notes?: Record<string, string>;
}

export interface GatewayOrderResult {
  provider: string;
  gatewayOrderId: string;
  amountPaise: number;
  currency: string;
  status: string;
}

export interface GatewayPaymentStatusResult {
  provider: string;
  gatewayPaymentId: string;
  gatewayOrderId: string | null;
  amountPaise: number;
  currency: string;
  state: InternalPaymentState;
  method: string | null;
}

export interface NormalizedWebhookEvent {
  provider: string;
  eventId: string;
  eventType: string;
  gatewayOrderId: string | null;
  gatewayPaymentId: string | null;
  amountPaise: number | null;
  currency: string;
  method: string | null;
  status: string;
  sanitizedPayload: Record<string, unknown>;
}

export interface CreateRefundInput {
  gatewayPaymentId: string;
  amountPaise: number;
  idempotencyKey: string;
  notes?: Record<string, string>;
}

export interface RefundResult {
  supported: boolean;
  gatewayRefundId?: string;
  status?: string;
  error?: string;
}

export interface PaymentGatewayAdapter {
  readonly providerName: string;
  readonly configured: boolean;
  createGatewayOrder(input: CreateGatewayOrderInput): Promise<GatewayOrderResult>;
  verifyPaymentSignature(params: {
    gatewayOrderId: string;
    gatewayPaymentId: string;
    signature: string;
  }): Promise<boolean>;
  verifyWebhookSignature(rawBody: string, signature: string): Promise<boolean>;
  fetchPaymentStatus(gatewayPaymentId: string): Promise<GatewayPaymentStatusResult>;
  fetchGatewayOrder(gatewayOrderId: string): Promise<GatewayOrderResult>;
  createRefund(input: CreateRefundInput): Promise<RefundResult>;
  normalizeWebhookEvent(
    rawBody: string,
    headers?: Record<string, string | null>,
  ): NormalizedWebhookEvent;
}

/** Exact integer paise conversion for INR amounts (avoids float drift). */
export function inrToPaise(amountInr: number): number {
  if (!Number.isFinite(amountInr) || amountInr < 0) {
    throw new Error('Amount INR must be a finite non-negative number.');
  }
  const fixed = amountInr.toFixed(2);
  const [rupees, paise] = fixed.split('.');
  return Number(rupees) * 100 + Number(paise);
}

/** Constant-time string comparison for HMAC signatures. */
export function constantTimeEqual(a: string, b: string): boolean {
  if (!a || !b || a.length !== b.length) return false;
  let mismatch = 0;
  for (let i = 0; i < a.length; i++) {
    mismatch |= a.charCodeAt(i) ^ b.charCodeAt(i);
  }
  return mismatch === 0;
}

/** Computes lowercase hex HMAC-SHA256 using Web Crypto API. */
export async function computeHmacSha256Hex(message: string, secret: string): Promise<string> {
  const enc = new TextEncoder();
  const key = await crypto.subtle.importKey(
    'raw',
    enc.encode(secret),
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const digest = await crypto.subtle.sign('HMAC', key, enc.encode(message));
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/** Removes card/UPI/bank-sensitive fields before storing webhook payload for audit. */
export function sanitizeWebhookPayload(raw: Record<string, unknown>): Record<string, unknown> {
  const banned = new Set([
    'card', 'card_id', 'vpa', 'bank', 'wallet', 'email', 'contact',
    'acquirer_data', 'upi', 'notes', 'token_id',
  ]);
  const out: Record<string, unknown> = {};
  for (const [k, v] of Object.entries(raw)) {
    if (banned.has(k.toLowerCase())) continue;
    if (v && typeof v === 'object' && !Array.isArray(v)) {
      out[k] = sanitizeWebhookPayload(v as Record<string, unknown>);
    } else {
      out[k] = v;
    }
  }
  return out;
}

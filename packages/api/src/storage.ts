import type { SupabaseClient } from '@supabase/supabase-js';
import type { PlazStorageBucket } from '@plaz/types';

export interface UploadMediaOptions {
  supabase: SupabaseClient;
  bucket: PlazStorageBucket;
  path: string;
  file: Blob | File;
  contentType: string;
  maxRetries?: number;
  signal?: AbortSignal;
  onProgress?: (percent: number) => void;
  /** Optional metadata commit executed immediately after upload; orphan object removed if it fails. */
  commitMetadata?: (checksumHex: string) => Promise<{ error: { message: string } | null }>;
}

export interface UploadMediaResult {
  ok: boolean;
  bucket: PlazStorageBucket;
  path: string;
  checksumHex?: string;
  scanStatus?: 'pending' | 'clean' | 'quarantined' | 'scan_failed';
  error?: string;
}

export async function computeSha256Hex(blob: Blob): Promise<string> {
  const buf = await blob.arrayBuffer();
  const digest = await crypto.subtle.digest('SHA-256', buf);
  return Array.from(new Uint8Array(digest))
    .map((b) => b.toString(16).padStart(2, '0'))
    .join('');
}

/**
 * Shared client-side upload helper with SHA-256 checksum, retry, abort check,
 * orphan storage cleanup on DB metadata failure, and automatic server-side
 * quarantine/scan invocation (`media-validate-upload`).
 */
export async function uploadMediaWithRetry(
  opts: UploadMediaOptions,
): Promise<UploadMediaResult> {
  const maxRetries = opts.maxRetries ?? 2;
  let lastError = 'Upload failed.';

  opts.onProgress?.(5);
  const checksumHex = await computeSha256Hex(opts.file);

  for (let attempt = 0; attempt <= maxRetries; attempt++) {
    if (opts.signal?.aborted) {
      return { ok: false, bucket: opts.bucket, path: opts.path, error: 'Upload cancelled.' };
    }

    opts.onProgress?.(20 + attempt * 10);
    const { error: uploadErr } = await opts.supabase.storage
      .from(opts.bucket)
      .upload(opts.path, opts.file, {
        contentType: opts.contentType,
        upsert: false,
      });

    if (!uploadErr) {
      opts.onProgress?.(70);

      if (opts.commitMetadata) {
        const metaRes = await opts.commitMetadata(checksumHex);
        if (metaRes.error) {
          // Clean up orphaned object immediately
          await opts.supabase.storage.from(opts.bucket).remove([opts.path]);
          return {
            ok: false,
            bucket: opts.bucket,
            path: opts.path,
            error: `Metadata save failed (uploaded file cleaned up): ${metaRes.error.message}`,
          };
        }
      }

      opts.onProgress?.(85);
      // Invoke fail-closed server-side validation + malware scan
      const { data: scanData } = await opts.supabase.functions.invoke('media-validate-upload', {
        body: { bucket: opts.bucket, path: opts.path, expectedMime: opts.contentType },
      });

      opts.onProgress?.(100);
      return {
        ok: true,
        bucket: opts.bucket,
        path: opts.path,
        checksumHex,
        scanStatus: (scanData?.scanStatus as UploadMediaResult['scanStatus']) ?? 'pending',
      };
    }

    lastError = uploadErr.message;
  }

  return { ok: false, bucket: opts.bucket, path: opts.path, error: lastError };
}

/**
 * Requests a short-lived signed URL via server-side `media-signed-url` Edge Function.
 * Never bypasses scan status, source validity, legal restriction, or audit logging.
 */
export async function requestSignedMediaUrl(params: {
  supabase: SupabaseClient;
  targetType:
    | 'seller_document'
    | 'partner_document'
    | 'lab_report'
    | 'seller_media'
    | 'order_evidence'
    | 'customer_disclosure'
    | 'product_staging';
  targetId: string;
  download?: boolean;
}): Promise<{ url: string | null; expiresInSeconds?: number; displayStatus?: string; error?: string }> {
  const { data, error } = await params.supabase.functions.invoke('media-signed-url', {
    body: {
      targetType: params.targetType,
      targetId: params.targetId,
      download: Boolean(params.download),
    },
  });

  if (error || !data?.signedUrl) {
    return {
      url: null,
      error: error?.message ?? data?.error ?? 'Unable to generate secure file URL.',
    };
  }

  return {
    url: String(data.signedUrl),
    expiresInSeconds: Number(data.expiresInSeconds ?? 300),
    displayStatus: typeof data.displayStatus === 'string' ? data.displayStatus : undefined,
  };
}

// =============================================================================
// Shared persistence helper for media-validate-upload (F12.40B / F39-P1-01)
// Ensures every metadata table UPDATE error is checked and never swallowed.
// =============================================================================

export interface UpdateResultLike {
  error: { code?: string; message: string } | null;
}

export interface PersistClientLike {
  from(table: string): {
    update(patch: Record<string, unknown>): {
      eq(column: string, value: string): PromiseLike<UpdateResultLike>;
    };
  };
}

export interface PersistScanOutcome {
  ok: boolean;
  failedTable?: string;
  errorCode?: string;
  errorMessage?: string;
}

export async function persistMediaScanResult(
  adminClient: PersistClientLike,
  bucket: string,
  path: string,
  patch: { scan_status: 'clean' | 'quarantined' | 'scan_failed'; sha256_checksum: string },
): Promise<PersistScanOutcome> {
  const targets: Array<{ table: string; matchColumn: string }> = [];

  if (bucket === 'product-media-staging') {
    targets.push({ table: 'product_images', matchColumn: 'staging_path' });
  } else if (bucket === 'seller-media') {
    targets.push({ table: 'seller_media', matchColumn: 'storage_path' });
  } else if (bucket === 'verification-documents' && path.includes('/originals/partner_docs/')) {
    targets.push({ table: 'partner_documents', matchColumn: 'storage_path' });
  } else if (
    bucket === 'identity-documents' ||
    (bucket === 'verification-documents' && path.includes('/originals/seller_docs/'))
  ) {
    targets.push({ table: 'seller_documents', matchColumn: 'storage_path' });
    targets.push({ table: 'lab_reports', matchColumn: 'storage_path' });
  } else if (bucket === 'verification-documents' && path.includes('/disclosures/')) {
    targets.push({ table: 'customer_disclosures', matchColumn: 'disclosure_path' });
  } else if (bucket === 'order-evidence') {
    targets.push({ table: 'order_evidence', matchColumn: 'storage_path' });
  }

  for (const target of targets) {
    const res = await adminClient.from(target.table).update(patch).eq(target.matchColumn, path);
    if (res?.error) {
      return {
        ok: false,
        failedTable: target.table,
        errorCode: res.error.code,
        errorMessage: res.error.message,
      };
    }
  }

  return { ok: true };
}

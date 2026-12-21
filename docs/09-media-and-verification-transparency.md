# 09. Media, Document & Verification Transparency Runbook

## Architecture Summary (Migration `00015`)
- **Six Active Canonical Buckets (JPEG/PNG/WebP & PDF only — zero video):**
  1. `product-media-staging` (private, 5 MB raw / 3 MB target)
  2. `product-images` (public read **only** — zero client INSERT/UPDATE/DELETE; server-promoted via `media-promote-public`)
  3. `seller-media` (private, 5 MB)
  4. `verification-documents` (private, 15 MB — separates `/originals/seller_docs/`, `/originals/inspections/`, and `/disclosures/`)
  5. `identity-documents` (restricted private, 10 MB — zero `quality_inspector`/reviewer access)
  6. `order-evidence` (private, 8 MB — path bound strictly to `<order_id>/<stage>/<evidence_uuid>.<ext>`)
- **Four Legacy `00010` Buckets Retired Safely:** `seller-kyc-docs`, `lab-reports`, `inspection-evidence`, `proof-of-delivery`. All permissive policies dropped, `public = FALSE`, existing objects tracked in `public.legacy_storage_inventory` with read-only owner/staff preservation.

## Malware Scanning (Self-Hosted ClamAV, Fail-Closed)
Deploy `services/clamav-scanner/` privately and set Supabase Edge Function secrets:
- `MALWARE_SCANNER_PROVIDER=clamav`
- `MALWARE_SCANNER_API_URL=https://...`
- `MALWARE_SCANNER_API_KEY=<secret>`

If the scanner is unconfigured, unreachable, times out (`10s`), or returns inconclusive results, `media-validate-upload` **fails closed** (`scan_status = 'scan_failed'` / `'quarantined'`), blocking all reviewer and customer access.

## Disclosure Revocation Notice
- All customer disclosures are served via Edge Function `media-signed-url` (5-min TTL; identity docs use 2-min TTL).
- `check_disclosure_deliverability()` re-validates **both** the disclosure copy and live source record on every request.
- Revocation halts all **new** signed URLs immediately. Already-issued URLs remain usable solely until their short expiry expires.

## Legal Restriction, Restoration & Erasure
- `legal_restrict_evidence(table, id, reason, order_ref)` — restricts access & revokes linked disclosures (`super_admin` / `service_role`).
- `legal_restore_evidence(table, id, reason)` — restores `'restricted'` rows only (blocks restoring `'erased_legal_order'`; disclosures remain revoked until manually re-approved).
- `legal_erase_evidence_pii(table, id, order_ref, reason)` — clears DB PII across `seller_documents`, `lab_reports`, `quality_inspections`, `seller_media`, and linked `customer_disclosures`, **and queues async Storage object erasure** (originals, thumbnails, inspection paths, disclosure copies) via `media-legal-erase-worker`. Encrypted backups roll off per retention schedule; non-PII audit logs stay preserved.

## Rollback & Recovery
- Fresh DB: Transaction rolls back automatically on failure.
- Pre-data rollback: Revert `00015`-created policies/tables in a dedicated maintenance script (never drop buckets containing objects).
- Post-launch: Strictly forward additive migrations (`00016+`).

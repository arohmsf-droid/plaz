# 04. Security & Row Level Security (RLS) Strategy

## Core Security Principles

1. **Default-deny RLS** enabled on all **66** tables in `public` (`00007`, `00011`, `00014`, `00015`).
2. **Never expose `SUPABASE_SERVICE_ROLE_KEY`** (or `sb_secret_` keys) to Next.js client bundles, Expo mobile bundles, or Git repositories.
3. **Locked `search_path = public`** on every `SECURITY DEFINER` function, with `REVOKE ALL ... FROM PUBLIC, anon, authenticated` on trigger functions and internal helpers.
4. **Immutable financial, audit & evidence records:** `audit_logs` and `financial_ledger_entries` reject `UPDATE`/`DELETE`. All 6 evidence tables (`seller_documents`, `lab_reports`, `quality_inspections`, `seller_media`, `customer_disclosures`, `order_evidence`) block hard `DELETE` via `prevent_evidence_hard_delete()`.
5. **Strict input validation** using `@plaz/validation` (Zod + magic-byte inspection + RFC 4122 UUID path rules) on clients and server handlers.
6. **Images & PDFs only (zero video):** Only `image/jpeg`, `image/png`, `image/webp`, and (for document/evidence buckets) `application/pdf` are permitted.
7. **Zero stored-value wallet:** Customer recharge wallets remain disabled pending separate regulatory review.

## Six-Bucket Storage Architecture (Migration `00015`, Option A)

| Bucket | Visibility | Max Size | Access Rule |
|---|---|---|---|
| `product-media-staging` | **Private** | 5 MB (3 MB target) | Seller owner upload/read strictly under `<seller_id>/<product_id>/<uuid>.<ext>`; admin/inspector/reviewer read. |
| `product-images` | **Public Read Only** | 3 MB | **Zero client `INSERT`/`UPDATE`/`DELETE` policies.** Only server Edge Function `media-promote-public` promotes clean, approved images. |
| `seller-media` | **Private** | 5 MB | Seller owner upload/read under `<seller_id>/<category>/<uuid>.<ext>`; admin read. |
| `verification-documents` | **Private** | 15 MB | Separates `/originals/seller_docs/` (seller upload; owner + compliance staff read), `/originals/inspections/` (inspector/admin upload & read), and `/disclosures/` (**zero client policies** — served only via `media-signed-url`). |
| `identity-documents` | **Restricted Private** | 10 MB | Owner seller upload/read; `super_admin`, `admin`, and `finance_manager` read only (**zero `quality_inspector`, `verification_reviewer`, `ops_manager`, `hub_manager`, or `support_agent` access**). |
| `order-evidence` | **Private** | 8 MB | Path strictly `<order_id>/<stage>/<uuid>.<ext>`. Stage-scoped inserts matching `user_can_insert_order_evidence()`. Non-admin reads require `scan_status = 'clean'`; customer reads additionally require `customer_visible = TRUE`. |

### Retired Legacy `00010` Buckets (Safely Preserved)
`seller-kyc-docs`, `lab-reports`, `inspection-evidence`, and `proof-of-delivery` are kept `public = FALSE` with **zero upload policies**. All original permissive policies were dropped. Pre-existing objects are snapshotted into `public.legacy_storage_inventory` with strict read-only preservation policies for authorized owners/staff.

## Malware Scanning & Signed URL Delivery
- **Fail-closed ClamAV adapter** (`supabase/functions/_shared/malware-scanner.ts` + `services/clamav-scanner/`): verifies magic bytes, rejects spoofed MIME types and video, computes SHA-256, and scans via self-hosted `clamd`. Any outage, timeout (`10s`), inconclusive response, or missing configuration sets `scan_status = 'scan_failed'` (quarantined) and queues `media_rescan`.
- **Upload validator authorization:** `media-validate-upload` validates path safety and checks caller role/ownership for the exact `(bucket, path)` **before** downloading, scanning, updating metadata, or deleting invalid files.
- **Short-lived signed URLs (`media-signed-url`):**
  - Identity documents: `120s` (2 min) TTL; mandatory `SENSITIVE_MEDIA_SIGNED_URL_ISSUED` audit log.
  - Verification originals, seller media, product staging, order evidence: `300s` (5 min) TTL; mandatory audit log; enforces `scan_status = 'clean'`, `legal_restriction_status = 'none'`, and role/order/assignment ownership.
  - Customer disclosures: `300s` (5 min) TTL; re-runs `public.check_disclosure_deliverability()` on **every** request to re-verify both disclosure copy and live source record (expiry, revocation, scan status, redaction confirmation, legal restrictions). Revocation stops new signed URLs immediately; already-issued URLs expire naturally within 5 min.

## Legal Restriction, Restoration & Complete Erasure
- `legal_restrict_evidence(table, id, reason, order_ref)` — `super_admin`/`service_role` only; restricts access, revokes linked disclosures, and writes `audit_logs`.
- `legal_restore_evidence(table, id, reason)` — restores `'restricted'` rows only (never `'erased_legal_order'`); disclosures remain revoked until manually re-approved.
- `legal_erase_evidence_pii(table, id, order_ref, reason)` — clears DB PII across `seller_documents`, `lab_reports`, `quality_inspections`, `seller_media`, and linked `customer_disclosures`, then queues async `storage_legal_erase` jobs for every related original, thumbnail, `evidence_paths` object, and disclosure copy. `media-legal-erase-worker` stamps `storage_object_erased_at` only after all queued jobs for that record succeed.

## Edge Function Authentication
All **14** Edge Functions enforce verified authentication:
- **Admin/Reviewer JWT (no cron bypass for promotions/disclosures):** `media-promote-public`, `media-publish-disclosure`.
- **Authenticated caller + strict ownership/role check:** `media-validate-upload`, `media-signed-url`, `offer-reserve-capacity`, `payments-create-order`.
- **CRON_SECRET (constant-time) or authorized admin JWT:** `media-legal-erase-worker`, `notifications-dispatch`, `product-tag-revoke`, `recovery-sweep`, `refunds-process`, `settlements-generate`, `verification-expiry-alerts`.
- **Signed webhook verification:** `payments-webhook`.

## Identified Security Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Privilege escalation via client metadata | Roles live in `public.user_roles`, writable only by `super_admin`/`admin` |
| Unauthorized cross-seller data or facility linkage | RLS checks `seller_id = public.current_seller_id()`; composite FK `(facility_id, seller_id)` references `seller_facilities(id, seller_id)` |
| Seller self-approving documents, media, labs, or images | `trg_seller_documents_guard`, `trg_lab_reports_guard`, `trg_seller_media_guard`, and `trg_product_images_guard` lock privileged columns |
| Unapproved/unscanned product image metadata exposure | `00015` replaces `product_images_read` to require `review_status = 'approved' AND scan_status = 'clean' AND published_path IS NOT NULL` |
| Cross-user deletion via scan Edge Function | `media-validate-upload` validates safe UUID path and caller ownership/role before any service-role download or deletion |
| Customer reading internal/unscanned order evidence | `storage_order_evidence_read` and `media-signed-url` require `scan_status = 'clean'` and `customer_visible = TRUE` for customers |
| Tampered payment or settlement amounts | Client never writes `payments` or `financial_ledger_entries`; only verified Edge Function webhooks |
| Expired/revoked/restricted source keeping disclosure live | `trg_*_sync_disc` auto-revokes disclosures AND `check_disclosure_deliverability()` re-validates on every URL request |
| Dev preview accidentally left on in prod | Hard-gated by `process.env.NODE_ENV !== 'production'` and `NEXT_PUBLIC_ENABLE_DEV_PREVIEW=false` |
| User mutating notification content beyond `read_at` | `00014` `BEFORE UPDATE` trigger `trg_notifications_guard_update` restricts non-admins to `read_at` only |

## Documented Future Prerequisites (Not Yet Implemented)
1. **Phone-only SMS OTP signup:** Before enabling email-less phone OTP signup in Supabase Auth, drop `NOT NULL` on `public.users.email` and add `CHECK (email IS NOT NULL OR phone IS NOT NULL)`.
2. **Financial ledger balanced debit/credit enforcement:** **Mandatory prerequisite before live payment settlements.** Add `journal_batch_id UUID` + deferred constraint trigger asserting `SUM(debits) = SUM(credits)` per journal batch, and emit offsetting pairs from `payments-webhook` and `refunds-process`.
3. **Live PostgreSQL/Supabase integration test execution:** Run `supabase/bootstrap_all.sql` and `supabase/tests/media_rls_integration.sql` on a staging Supabase Cloud project (plus negative role tests) before production launch.

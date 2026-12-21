# 04. Security & Row Level Security (RLS) Strategy

## Core Security Principles

1. **Default-deny RLS** enabled on every table in `public` (`00007_rls_policies.sql`).
2. **Never expose `SUPABASE_SERVICE_ROLE_KEY`** to Next.js client bundles, Expo mobile bundles, or Git repositories.
3. **Locked `search_path`** on every `SECURITY DEFINER` helper (`has_role`, `is_admin`, `current_seller_id`, `current_customer_id`, `current_delivery_partner_id`, `handle_new_auth_user`, `log_admin_audit`).
4. **Immutable financial & audit records:** `audit_logs` and `financial_ledger_entries` reject `UPDATE` and `DELETE` via `trg_*_immutable` triggers.
5. **Strict input validation** using `@plaz/validation` (Zod) on both client forms and server handlers.
6. **Zero stored-value wallet:** Customer recharge wallets are disabled at architecture and config level pending regulatory review.

## Private Supabase Storage Bucket Policy

| Bucket | Public? | Access Rule |
|---|---|---|
| `seller-kyc-docs` | **Private** | Owner seller + admin/quality_inspector only (signed URLs, 5 min TTL) |
| `lab-reports` | **Private** | Owner seller + admin/quality_inspector only (signed URLs) |
| `inspection-evidence` | **Private** | Admin/quality_inspector + owning seller read |
| `proof-of-delivery` | **Private** | Assigned partner upload; ops/admin/customer-of-order read via signed URL |
| `product-images` | Public Read | Seller owner upload/delete; public CDN read for approved products |

## Identified Security Risks & Mitigations

| Risk | Mitigation |
|---|---|
| Privilege escalation via client metadata | Roles live in `public.user_roles`, writable only by `super_admin`/`admin` |
| Unauthorized cross-seller data access | RLS checks `seller_id = public.current_seller_id()` on products, docs, orders, settlements |
| Tampered payment or settlement amounts | Client never writes `payments` or `financial_ledger_entries`; only verified Edge Function webhooks |
| Expired compliance docs staying live | Scheduled Edge Function marks expired items and revokes/flags badges; expiry timestamps indexed |
| Dev preview accidentally left on in prod | Hard-gated by `process.env.NODE_ENV !== 'production'` |
| User mutating notification content beyond `read_at` | `00014` `BEFORE UPDATE` trigger `trg_notifications_guard_update` restricts non-admins to `read_at` only |

## Documented Future Prerequisites (Not Yet Implemented)
1. **Phone-only SMS OTP signup:** Before enabling email-less phone OTP signup in Supabase Auth, drop `NOT NULL` on `public.users.email` and add `CHECK (email IS NOT NULL OR phone IS NOT NULL)`.
2. **Financial ledger balanced debit/credit enforcement:** **Mandatory prerequisite before live payment settlements.** Add `journal_batch_id UUID` + deferred constraint trigger asserting `SUM(debits) = SUM(credits)` per journal batch, and emit offsetting pairs from `payments-webhook` and `refunds-process`.

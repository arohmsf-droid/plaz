# Supabase Edge Functions (Planned)

All privileged operations requiring `SUPABASE_SERVICE_ROLE_KEY`, payment gateway secrets, or external provider keys MUST execute in Supabase Edge Functions (Deno) — never in frontend browsers or mobile apps.

Planned Edge Functions:
1. `payments-create-order` — Creates regulated payment gateway order and records `public.payments`.
2. `payments-webhook` — Verifies gateway HMAC signature, captures payment, appends `financial_ledger_entries`, transitions order status.
3. `refunds-process` — Admin-triggered refund execution via payment gateway API.
4. `verification-expiry-alerts` — Scheduled cron checking `seller_documents`, `lab_reports`, and `awarded_verification_badges` expiring soon.
5. `settlements-generate` — Generates period-based `seller_settlements` from ledger entries.
6. `notifications-dispatch` — Dispatches SMS/OTP, email, and push notifications via configured providers.

-- =============================================================================
-- Migration 00052: Least-Privilege service_role Table Grants (F39-P1-01)
-- Phase: F12.40B — LOCAL ONLY (NOT applied to Staging or Production)
--
-- Root Cause:
--   On Staging, pg_default_acl for owner role `postgres` in schema `public`
--   omits `service_role` ({postgres=arwdDxtm/postgres}). Tables created by
--   `postgres` receive zero service_role privileges unless explicitly granted.
--
-- Least-Privilege Audit (all 8 tables from F12.39):
--   - public.partner_documents:
--       media-signed-url/index.ts:115      -> SELECT
--       media-validate-upload/index.ts:208 -> UPDATE
--       Minimum required: SELECT, UPDATE (no INSERT, no DELETE, no ALL).
--   - Remaining 7 tables (customer_delivery_authorisations,
--     delivery_pod_records, hub_serviceable_postal_codes, inventory_movements,
--     order_revisions, review_request_idempotency, shipment_custody_events):
--       Zero Edge Function / service_role queries; accessed solely via
--       SECURITY DEFINER RPCs (owned by `postgres`) or authenticated RLS.
--       Intentionally left WITHOUT service_role grants.
--
-- Zero changes to RLS, policies, table ownership, PUBLIC, anon, or authenticated.
-- =============================================================================

BEGIN;

GRANT SELECT, UPDATE ON TABLE public.partner_documents TO service_role;

COMMIT;

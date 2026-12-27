-- =============================================================================
-- Rollback 00052: Reverts least-privilege service_role grant on partner_documents
-- Restores exact pre-00052 privilege state (service_role SELECT/UPDATE = false).
-- =============================================================================

BEGIN;

REVOKE SELECT, UPDATE ON TABLE public.partner_documents FROM service_role;

COMMIT;

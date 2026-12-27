-- =============================================================================
-- PLAZ Scheduled Worker Cron Reference (F12.46C3 — LOCAL TEMPLATE ONLY)
-- DO NOT execute remotely without explicit owner approval and configured
-- Supabase Vault secrets (`plaz_project_url`, `plaz_cron_secret`).
--
-- Schedule frequencies (UTC):
--   - payments-recovery-worker:   every 5 min  ('*/5 * * * *')
--   - recovery-sweep:             every 10 min ('*/10 * * * *')
--   - media-rescan-worker:        every 15 min ('*/15 * * * *')
--   - media-legal-erase-worker:   hourly       ('5 * * * *')
--   - notifications-dispatch:     every 2 min  ('*/2 * * * *')
--   - verification-expiry-alerts: daily 02:00  ('0 2 * * *')
-- =============================================================================

-- Example registration (requires pg_cron + pg_net + Vault secrets):
/*
SELECT cron.schedule(
  'plaz-payments-recovery-worker',
  '*/5 * * * *',
  $$
  SELECT net.http_post(
    url := (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'plaz_project_url') || '/functions/v1/payments-recovery-worker',
    headers := jsonb_build_object(
      'Content-Type', 'application/json',
      'x-cron-secret', (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'plaz_cron_secret')
    ),
    body := '{}'::jsonb
  );
  $$
);
*/

# PLAZ ClamAV Scanner — Cloud Deployment, Activation & Rollback Guide

This guide activates the provider-agnostic scanner in `tools/clamav-dev/` on any container platform (Fly.io, Render, Railway, AWS ECS/Fargate, GCP Cloud Run, or self-hosted VM) when you are ready to satisfy **`INFRA-01`**.

## 1. Container & Resource Requirements
- **Image 1 (`clamd`):** `clamav/clamav:stable` (internal network only — **never expose TCP `3310` publicly**).
  - Recommended sizing: **2 vCPU / 2–4 GB RAM** (ClamAV signatures require ~1.2–1.5 GB resident memory).
  - Persistent volume: `/var/lib/clamav` (survives restarts; updated via `freshclam`).
- **Image 2 (`clamav-rest`):** build from `tools/clamav-dev/Dockerfile` (runs as non-root `node`).
  - Required env vars:
    - `CLAMD_HOST=<internal-clamd-hostname>`
    - `CLAMD_PORT=3310`
    - `CLAMD_TIMEOUT_MS=8000`
    - `MALWARE_SCANNER_API_KEY=<strong-random-64-hex-secret>`
  - Put behind **HTTPS/TLS** (mandatory outside `127.0.0.1`). Keep `POST /scan` authenticated with Bearer token at all times.

## 2. Configure Supabase Secrets (Staging or Production)
Run locally with the Supabase CLI — never paste secret values into chat or Git:

```powershell
npx --yes supabase secrets set --project-ref <PROJECT_REF> `
  MALWARE_SCANNER_API_URL=https://<your-private-scanner-host> `
  MALWARE_SCANNER_API_KEY=<strong-random-64-hex-secret>
```

Verify secret names exist (values are never shown):
```powershell
npx --yes supabase secrets list --project-ref <PROJECT_REF>
```

## 3. Post-Activation Health & Acceptance Checks
1. `GET https://<host>/health` → HTTP `200` `{"ok":true,"engine":"clamav","clamd":"PONG"}`.
2. Missing/wrong Bearer token on `POST /scan` → HTTP `401`.
3. Upload a clean synthetic PDF via Seller `/seller/kyc` → verify `seller_documents.scan_status = 'clean'` and Admin signed-URL preview works (`audit_logs` recorded).
4. Upload the harmless standard EICAR signature in isolated Staging → verify `scan_status = 'quarantined'` and Admin preview/approval is blocked.
5. Temporarily stop `clamd` → verify `POST /scan` returns HTTP `503` `scan_failed` (fail-closed), then restart and confirm recovery.

## 4. Instant Rollback (Reverts to Fail-Closed Quarantine)
```powershell
npx --yes supabase secrets unset --project-ref <PROJECT_REF> `
  MALWARE_SCANNER_API_URL MALWARE_SCANNER_API_KEY
```
Unsetting both secrets immediately restores fail-closed quarantine mode without any database or code rollback.

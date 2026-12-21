# PLAZ Self-Hosted ClamAV Malware Scanner

Lightweight HTTP wrapper around `clamd` used by Edge Function `media-validate-upload`.

- **Health check:** `GET /health` → `200 { ok: true, clamd: "PONG" }`
- **Scan endpoint:** `POST /scan` with `Authorization: Bearer <MALWARE_SCANNER_API_KEY>` and raw file bytes (`<= 16 MB`, `10s` timeout)
- **Fail-closed contract:** Any timeout, network failure, `5xx`, or missing `MALWARE_SCANNER_API_URL` causes `media-validate-upload` to mark the file `quarantined` / `scan_failed` so reviewers and customers **cannot** open it.
- **Signature updates:** Run `freshclam` every 4 hours; alert operations if database age exceeds 24 hours.

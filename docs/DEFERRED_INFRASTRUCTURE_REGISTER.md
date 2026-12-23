# PLAZ — Deferred Infrastructure Register

This register tracks paid or externally hosted infrastructure intentionally deferred during development under the **Development-First Execution Policy**. No deferred service may be bypassed or weakened; every item below is a **mandatory Production launch gate**.

| ID | Service / Dependency | Status | Cost Avoided (Dev) | Local / Dev Substitute | Mandatory Production Launch Gate |
|---|---|---|---|---|---|
| `INFRA-01` | Hosted ClamAV REST scanner (`MALWARE_SCANNER_API_URL`, `MALWARE_SCANNER_API_KEY`) | Deferred | Paid container hosting (e.g., ~\$10–30/mo) | Local Docker ClamAV (`tools/clamav-dev/`, loopback `127.0.0.1:8088`, `ClamAV 1.5.5`) | Hosted private ClamAV running with TLS + Bearer auth; Staging/Prod secrets configured; real clean PDF/image scan, EICAR quarantine, outage fail-closed (`503`), and recovery tests PASS; Seller KYC end-to-end acceptance PASS. |
| `INFRA-02` | Payment Gateway (`PAYMENT_GATEWAY_NAME`, `KEY_ID`, `KEY_SECRET`, `WEBHOOK_SECRET`) | Deferred | Sandbox/merchant onboarding & gateway setup | Orders stop at `pending_payment` (`payments-create-order` / `payments-webhook` guarded) | Merchant KYC + webhook HMAC verification on raw body + live sandbox E2E capture/refund/settlement tests PASS + `payments-webhook` `verify_jwt` reviewed. |
| `INFRA-03` | Live Notifications (`NOTIFICATIONS_LIVE_ENABLED`) | Deferred | SMS/Email provider spend | Database rows / dry-run log mode (default `false`) | Provider credentials configured, rate limits/deduplication verified, delivery templates approved. |
| `INFRA-04` | Mobile Build Pipeline (`apps/delivery` EAS / Android SDK) | Deferred | Paid EAS build minutes / dedicated build host | Local TypeScript & code checks; template saved | Signed Android/iOS builds verified on physical device with live auth, role guards, GPS, and assignment persistence. |

## Policy Rules
1. Fail-closed security controls remain active at all times (`scan_status = 'clean'` required before Admin preview/approval; orders stop at `pending_payment`).
2. Never commit credentials, API keys, or `.env` files to Git.
3. Revisit this register before any Production cutover checklist sign-off.

# 07. Getting Started (Windows 11 — Lightweight Setup)

## Machine Requirements
- Node.js 20+ (verified: `v24.19.0`)
- npm 10+ (verified: `11.17.0`)
- Git (verified: `2.55.0`)
- **No Docker required** — connects directly to Supabase Cloud.

## 1. Install Dependencies
From the `plaz/` directory:

```powershell
npm install
```

## 2. Configure Environment Variables
Copy `.env.example` into each web app you plan to run:

```powershell
Copy-Item .env.example apps\admin\.env.local
Copy-Item .env.example apps\seller\.env.local
Copy-Item .env.example apps\customer\.env.local
Copy-Item .env.example apps\partner\.env.local
```

For the standalone Expo mobile app (`apps/delivery`), create `apps/delivery/.env` containing only `EXPO_PUBLIC_SUPABASE_URL` and `EXPO_PUBLIC_SUPABASE_ANON_KEY`.

Server-only secrets (`SUPABASE_SERVICE_ROLE_KEY`, `CRON_SECRET`, `PAYMENT_GATEWAY_*`, `SMS_OTP_PROVIDER_API_KEY`, `EMAIL_PROVIDER_API_KEY`, `PUSH_NOTIFICATION_SERVER_KEY`) must **only** be configured via Supabase Edge Function secrets (`supabase secrets set`).

## 3. Run Checks, Tests & Builds

```powershell
npm test
npm run typecheck
npm run build:web
```

## 4. Run Individual Apps Locally (8 GB RAM Tip: Run 1–2 at a time)

```powershell
npm run dev:admin     # http://localhost:3000
npm run dev:seller    # http://localhost:3001
npm run dev:customer  # http://localhost:3002
npm run dev:partner   # http://localhost:3003
```

Standalone mobile app:
```powershell
cd apps\delivery
npm install
npx expo start
```

# PLAZ — Verified Local Products Marketplace

Complete multi-application marketplace platform built around a shared Supabase backend (PostgreSQL + PostGIS + Auth + Storage + Realtime + Edge Functions).

## Applications
| App | Path | Stack | Port / Runtime |
|---|---|---|---|
| **Admin Portal** | `apps/admin` | Next.js 15, TypeScript, Tailwind CSS | `http://localhost:3000` |
| **Seller Portal** | `apps/seller` | Next.js 15, TypeScript, Tailwind CSS | `http://localhost:3001` |
| **Customer Marketplace** | `apps/customer` | Next.js 15, TypeScript, Tailwind CSS | `http://localhost:3002` |
| **Delivery Partner App** | `apps/delivery` | React Native + Expo (standalone) | Expo Go / EAS Build |

## Shared Packages
- `@plaz/types` — Roles, domain entities, logistics, commercial, and verification types
- `@plaz/validation` — Strict Zod schemas shared across portals & onboarding
- `@plaz/business-logic` — Configurable logistics pricing, settlement, checkout, expiry & badge eligibility engines
- `@plaz/api` — Browser-safe Supabase client factory (anon key only)
- `@plaz/ui` — Shared PLAZ dark-blue design tokens

## Backend (`supabase/`)
- **Migrations `00001–00010`:** 40 tables (all 34 required + 6 supporting), PostGIS GIST indexes, non-recursive RLS policies, column-level security triggers, DB-level badge evidence validation, immutable `audit_logs` & `financial_ledger_entries`, and 5 Storage buckets with `storage.objects` RLS.
- **Seed (`supabase/seed/seed.sql`):** 4 launch categories (*Snacks, Dairy, Meat, Fruits & Vegetables*), 4 evidence-gated badge definitions, baseline subscription templates, and `marketplace.wallet_enabled = false`.
- **Edge Functions (`supabase/functions/`):** `payments-create-order`, `payments-webhook`, `refunds-process`, `settlements-generate`, `verification-expiry-alerts`, `notifications-dispatch`.

## Verification Commands
```powershell
npm install
npm test
npm run typecheck
npm run build:web
```

## Run Apps Locally
```powershell
npm run dev:admin     # http://localhost:3000
npm run dev:seller    # http://localhost:3001
npm run dev:customer  # http://localhost:3002
```

For the standalone mobile app:
```powershell
cd apps\delivery
npm install
npx expo start
```

> **Compliance & Secrets:** No stored-value customer wallet is implemented. Never commit `.env.local` files or expose `SUPABASE_SERVICE_ROLE_KEY` to any frontend or mobile app.

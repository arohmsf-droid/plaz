# 03. Authentication & RBAC Architecture

## Authentication Provider

PLAZ uses **Supabase Authentication** (`@supabase/ssr` for cookie-based Next.js App Router sessions, compatible with Server Components, Middleware, and Route Handlers).

## User Sync Trigger

When a user registers in `auth.users`, the PostgreSQL trigger `on_auth_user_created` automatically creates a matching record in `public.users`. Roles are **never** self-assigned by client input — they are stored strictly in `public.user_roles`.

## Role Matrix

| Role | Admin Portal | Scope |
|---|---|---|
| `super_admin` | Yes | Full platform access, role assignment, system settings, audit logs |
| `admin` | Yes | Marketplace ops, seller/product approvals, categories, disputes |
| `ops_manager` | Yes | Collection hubs, shipments, delivery partners, logistics rate rules |
| `quality_inspector` | Yes | Inspections, lab reports, FSSAI reviews, verification badge awards |
| `finance_manager` | Yes | Fees, commissions, settlements, refunds, financial ledger |
| `support_agent` | Yes | Customer orders, complaints, dispute resolution |
| `seller` | No (`apps/seller`) | Own profile, KYC docs, products, inventory, orders, settlements |
| `customer` | No (`apps/customer`) | Own profile, addresses, cart, orders, subscriptions, reviews |
| `delivery_partner` | No (`apps/delivery`) | Own profile, assigned pickups/deliveries, POD capture |

## Admin Portal Request Flow (`apps/admin`)

1. Next.js Middleware (`apps/admin/src/middleware.ts`) intercepts all routes under `/admin` and `/`.
2. If Supabase environment variables are configured:
   - Calls `supabase.auth.getUser()` to validate the JWT with Supabase Auth (never trusts unverified cookies alone).
   - Queries `public.user_roles` for the authenticated user and confirms at least one role in `ADMIN_PORTAL_ROLES`.
   - Unauthorized or non-admin users are redirected to `/login` with an explicit error code.
3. If Supabase environment variables are **not yet configured** (Phase 1 local setup):
   - In development (`NODE_ENV !== 'production'`) with `NEXT_PUBLIC_ENABLE_DEV_PREVIEW=true`, the founder can explicitly open the read-only UI Preview Shell labeled **No Auth / No Production Data**.
   - In production (`NODE_ENV === 'production'`), preview mode is hard-disabled and `/login` displays a configuration alert.

## Multi-Factor Authentication (MFA)
Before Phase 8 production launch, enforce TOTP MFA (`aal2`) via Supabase Auth for all `super_admin`, `admin`, and `finance_manager` accounts.

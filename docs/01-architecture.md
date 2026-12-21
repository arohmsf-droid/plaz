# 01. PLAZ Technical Architecture

## Overview

PLAZ is a verified local products marketplace and hub-and-spoke logistics platform. It operates as marketplace and logistics infrastructure rather than a conventional inventory-owning retailer.

## Monorepo Architecture

```text
plaz/
  apps/
    admin/       # Next.js (App Router), TypeScript, Tailwind CSS — Phase 1 Foundation
    seller/      # Next.js — Phase 3
    customer/    # Next.js — Phase 4
    delivery/    # React Native + Expo — Phase 7
  packages/
    types/           # Shared domain types, enums, DTOs
    validation/      # Shared Zod input validation schemas
    business-logic/  # Pure logistics pricing, commercial fee/settlement & badge rules
    api/             # Browser-safe Supabase client & public env loader
    ui/              # Shared PLAZ dark-blue design tokens
  supabase/
    migrations/      # Ordered SQL migrations (PostgreSQL 15+ / PostGIS)
    functions/       # Edge Functions plan (server-only secrets & webhooks)
    seed/            # Structural reference data (categories, badge defs, settings)
  docs/              # Architecture, schema, auth, RLS, roadmap & setup guides
```

**Package manager:** npm workspaces (native to Node 24; lightweight on Windows 11 with 8 GB RAM and zero extra daemon/Docker overhead).

## Core Domain Engines

### 1. Hub-and-Spoke Logistics Engine (`@plaz/business-logic/logistics`)
Fulfilment sequence:
1. Seller prepares order and drops off at designated origin PLAZ collection hub.
2. Hub receives, inspects, sorts, and consolidates by destination & delivery date.
3. Regional or interstate carrier/transport moves shipment to destination hub.
4. Destination hub sorts and dispatches last-mile delivery partner with POD capture.

Pricing is strictly rule-driven via `public.logistics_rate_rules`:
- Supports `same_city`, `same_state`, `interstate`.
- Uses `max(actualWeightKg, volumetricWeightKg)` where volumetric weight uses configurable divisor (default `5000`).
- Computes base fee, weight charge, distance charge, hub handling fee, cold-chain surcharge, last-mile fee.
- Splits gross logistics cost across PLAZ subsidy ratio, seller share ratio, and customer delivery charge.

### 2. Quality & Verification System (`@plaz/business-logic/verification`)
Four verification pillars:
1. FSSAI & regulatory documentation.
2. Accredited third-party lab testing evidence.
3. PLAZ hygiene & process verification.
4. Supplier traceability.

Policy enforcement:
- `awarded_verification_badges` enforces a database `CHECK` constraint requiring linked evidence (`quality_inspection_id`, `lab_report_id`, or `seller_document_id`).
- `evaluateBadgeEligibility()` blocks awards if required documents/reports/inspections are missing or expired.
- Organic/pesticide-free claims (`has_verified_organic_evidence`) default to `false` and require verified evidence.

### 3. Commercial & Revenue Engine (`@plaz/business-logic/commercial`)
All fees and rates are stored in PostgreSQL and editable by admins:
- `platform_fees` (customer & seller platform fees, fixed or percentage, min/max bounds).
- `seller_commissions` (global, category-level, or seller-specific).
- `subscription_plans` & `subscriptions` (free and paid customer/seller plans).
- `seller_settlements` + append-only `financial_ledger_entries` for complete reconciliation.

### 4. Payment Compliance Posture
- Customer payments flow solely through regulated payment gateways (e.g., Razorpay/Cashfree/Stripe) verified by server-side Edge Function webhooks.
- **No customer cash-recharge wallet or stored-value balance system is implemented.** `marketplace.wallet_enabled` is locked to `false` pending separate regulatory compliance review.

## Key External Dependencies & Integrations

| Integration | Scope | Secret Location |
|---|---|---|
| Supabase Cloud | Postgres + PostGIS + Auth + Storage + Realtime | Anon key in frontend; Service Role in Edge Functions only |
| Google Maps API | Geocoding, distance, route optimization | Server-side / restricted HTTP referrer key |
| Payment Gateway | Checkout capture, refunds, webhooks | Edge Functions only |
| SMS/OTP Provider | Phone verification & delivery OTP | Edge Functions only |
| Email / Push | Order, compliance expiry, settlement alerts | Edge Functions only |

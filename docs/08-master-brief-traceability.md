# 08. PLAZ Master Brief — Traceability Matrix, Diagrams & Completion Report

## 1. Architecture Summary
PLAZ runs as a modular npm-workspaces TypeScript monorepo sharing one managed PostgreSQL + PostGIS backend (Supabase Cloud):

- **Web Applications (4 roles, responsive):**
  - `apps/admin` (`:3000`) — Central Admin Portal (26 sidebar modules, live Supabase table browsers, interactive simulators)
  - `apps/seller` (`:3001`) — Seller Portal (onboarding, private KYC upload, dated daily offers, acceptance queue, production sheet, tags, settlements)
  - `apps/customer` (`:3002`) — Customer Marketplace (category discovery, storefronts, product evidence pages, checkout with replacement consent, orders, subscriptions, support, Knowledge Centre)
  - `apps/partner` (`:3003`) — Delivery Partner Web App (QR custody scans, hub receiving, POD, earnings, incidents)
- **Mobile-Ready Companion:** `apps/delivery` (standalone React Native + Expo TypeScript app sharing the same Supabase backend)
- **Shared Packages:** `@plaz/types`, `@plaz/validation`, `@plaz/business-logic`, `@plaz/api`, `@plaz/ui`
- **Database:** 12 additive SQL migrations (`00001`–`00012`, **61 tables**), bundled in `supabase/bootstrap_all.sql`, plus `supabase/seed/seed.sql`
- **Server-Side Edge Functions (9):** `payments-create-order`, `payments-webhook`, `refunds-process`, `settlements-generate`, `verification-expiry-alerts`, `notifications-dispatch`, `offer-reserve-capacity`, `recovery-sweep`, `product-tag-revoke`

---

## 2. Core Workflows Diagram (Pre-Order, Acceptance & 5–10 Min Rapid Recovery)

```mermaid
flowchart TD
  A["Seller Creates Dated Daily Offer (Base Unit Capacity + Pack Variants)"] --> B["Customer Checkout (Explicit Replacement Consent)"]
  B --> C["Atomic RPC: reserve_offer_capacity (Idempotent, Row-Locked)"]
  C --> D["Regulated Payment Gateway Capture (No Stored-Value Wallet)"]
  D --> E["Order Fulfilment Group + Seller Acceptance Request"]
  E --> F{"Seller Accepts Before Acceptance Deadline?"}
  F -->|Yes| G["Confirmed for Prep -> Production Sheet -> Hub Handover -> Delivery + POD"]
  F -->|No / Overdue / Rejected| H["0-1m: recovery-sweep Alerts Admin Ops"]
  H --> I["1-3m: Rank Candidates (7-Rule Engine)"]
  I --> J["3-5m: Parallel Replacement Offers (Short Window)"]
  J --> K{"Strict Equivalent + Consent?"}
  K -->|Yes & Accepted| L["5-7m: Atomic Allocation + Customer Notified"]
  K -->|Differs / Price / Date| M["Customer Approval Request"]
  K -->|None Available| N["7-10m: Urgent Admin Queue / Cancel & Refund"]
```

---

## 3. Simplified Entity-Relationship Overview

```mermaid
erDiagram
  USERS ||--o{ USER_ROLES : has
  SELLERS ||--o{ SELLER_AGREEMENTS : accepts
  SELLERS ||--o{ SELLER_DOCUMENTS : uploads
  SELLERS ||--o{ PRODUCTS : owns
  PRODUCTS ||--o{ PRODUCT_TAG_APPLICATIONS : applies
  PRODUCTS ||--o{ PRODUCT_ACTIVE_TAGS : carries
  PRODUCTS ||--o{ PRODUCT_TAG_EVENTS : logs
  PRODUCTS ||--o{ SELLER_PRODUCT_OFFERS : offers_daily
  SELLER_PRODUCT_OFFERS ||--o{ OFFER_PACK_VARIANTS : defines
  SELLER_PRODUCT_OFFERS ||--o{ OFFER_CAPACITY_RESERVATIONS : locks
  ORDERS ||--o{ ORDER_FULFILMENT_GROUPS : splits
  ORDER_FULFILMENT_GROUPS ||--o{ SELLER_ACCEPTANCE_REMINDERS : reminds
  ORDER_FULFILMENT_GROUPS ||--o{ REPLACEMENT_OFFERS : matches
  PRODUCT_BATCHES ||--o{ PRODUCT_RECALLS : triggers
  PRODUCT_RECALLS ||--o{ RECALL_AFFECTED_ITEMS : affects
  KNOWLEDGE_ARTICLES ||--o{ KNOWLEDGE_ACKNOWLEDGEMENTS : tracks
```

---

## 4. Feature Traceability Matrix (§1–§20)

| Brief § | Requirement | Screens / Routes | Backend / Logic | Database Tables | Automated Tests | Status |
|---|---|---|---|---|---|---|
| §2.1 | Customer experience | `apps/customer` (`/`, `/categories/[slug]`, `/products/[id]`, `/sellers/[slug]`, `/cart`, `/checkout`, `/orders`, `/subscriptions`, `/addresses`, `/support`, `/knowledge`) | `calculateCheckoutSummary`, `payments-create-order` | `customers`, `customer_addresses`, `carts`, `cart_items`, `orders`, `reviews`, `complaints` | `orders.test.ts` | Built (UI + schema + logic; live DB pending) |
| §2.2 | Seller experience | `apps/seller` (`/seller`, `/register`, `/seller/[section]`) | `sellerOnboardingSchema`, `evaluateOfferReservation`, `buildProductionSheetRollup` | `sellers`, `seller_agreements`, `seller_documents`, `products`, `seller_product_offers` | `validation.test.ts`, `offers-and-replacement.test.ts` | Built (UI + upload + schema + logic; live DB pending) |
| §2.3 | Delivery partner experience | `apps/partner` (`/`, `/scan`, `/hubs`, `/pod`, `/earnings`, `/incidents`) + `apps/delivery` (Expo) | Partner RLS policies, `proof-of-delivery` bucket | `delivery_partners`, `delivery_assignments`, `hub_inventory`, `logistics_shipments` | Typechecked | Built (web + mobile source; live DB pending) |
| §2.4 | Admin portal | `apps/admin` (`/admin`, `/admin/[section]` — 26 nav modules) | Live table browser + 5 interactive simulators | All 61 tables | Typechecked + built | Built (live DB pending) |
| §3 | Seller & product lifecycles | `/admin/sellers`, `/admin/products`, `/seller/profile` | Column-level guard triggers (`00009`) | `sellers`, `seller_agreements`, `products` | Schema validated | Built |
| §4 | Product-specific tags (`Base`, `Gold`, `Organic`) | `/admin/product-tags`, `/seller/verification`, `/knowledge` | `product-tag-revoke` Edge Function + `evaluateBadgeEligibility` | `product_tag_definitions`, `product_tag_applications`, `product_active_tags`, `product_tag_events` | `business-logic.test.ts` | Built |
| §5 | Quality, inspection, batch traceability & recall | `/admin/inspections`, `/admin/lab-reports`, `/admin/recalls` | `verification-expiry-alerts` Edge Function | `quality_inspections`, `lab_reports`, `product_batches`, `product_recalls`, `recall_affected_items` | Schema validated | Built |
| §6 | Pre-order & dated daily capacity marketplace | `/admin/offers`, `/seller/offers`, `/seller/production` | `reserve_offer_capacity` RPC + `offer-reserve-capacity` Edge Function + `offers.ts` | `seller_product_offers`, `offer_pack_variants`, `offer_capacity_reservations`, `offer_recurring_schedules`, `offer_events` | `offers-and-replacement.test.ts` | Built (logic + SQL + UI; live concurrency test pending DB) |
| §7 | Seller acceptance, reminders & 5–10m recovery | `/seller/acceptance`, `/admin/recovery` | `recovery-sweep` Edge Function | `order_fulfilment_groups`, `seller_acceptance_reminders` | Schema validated | Built |
| §8 | Automatic equivalent-seller replacement (7 rules) | `/customer/checkout`, `/admin/recovery` (`ReplacementSimulator`) | `evaluateEquivalentReplacement`, `rankReplacementCandidates` | `orders.allow_equivalent_replacement`, `replacement_offers` | `offers-and-replacement.test.ts` | Built |
| §9 | Pack-size flexibility & Custom Pack Friendly | `/seller/products`, `/seller/offers` | `convertPackUnitsToBase` | `products.pack_mode`, `sellers.is_custom_pack_friendly`, `offer_pack_variants` | `offers-and-replacement.test.ts` | Built |
| §10 | Order fulfilment & logistics | `/admin/hubs`, `/admin/logistics`, `/partner/scan` | `calculateLogisticsCost`, `classifyDeliveryScope` | `collection_hubs`, `hub_inventory`, `logistics_rate_rules`, `logistics_shipments`, `delivery_assignments` | `business-logic.test.ts`, `orders.test.ts` | Built |
| §11 | Commercial baseline (₹0 reg/monthly/cust fee; 4/5/6/8% launch comm; no wallet) | `/admin/commercial`, `/admin/settlements`, `/checkout` | `calculateSellerSettlement`, `payments-webhook`, `refunds-process`, `settlements-generate` | `platform_fees`, `seller_commissions`, `payments`, `refunds`, `seller_settlements`, `financial_ledger_entries`, `system_settings` | `business-logic.test.ts` | Built (live gateway credentials pending) |
| §12 | Support, disputes, reviews & claims | `/support`, `/admin/disputes` | `complaintSchema`, `reviewSchema` | `complaints`, `reviews`, `notifications` | Schema validated | Built |
| §13 | Knowledge & Guidance Centre | `/admin/knowledge`, `/seller/knowledge`, `/knowledge` | Public vs confidential SOP RLS | `knowledge_articles`, `knowledge_acknowledgements` | Schema validated | Built |
| §14–15 | Roles, maker-checker, audit & AI advisory logs | `/admin/approvals`, `/admin/audit-logs`, `/admin/settings` | `log_admin_audit`, `maker_checker_approvals` (`approved_by <> requested_by`) | `user_roles`, `audit_logs`, `maker_checker_approvals`, `ai_decision_logs`, `background_jobs` | Schema validated | Built |

---

## 5. Honest Remaining Blockers & External Credentials Needed
1. **Supabase Cloud project not yet connected** — live SQL execution of `supabase/bootstrap_all.sql`, PostGIS spatial queries, live concurrency test of `reserve_offer_capacity`, and live RLS/Auth testing require connecting your Supabase project (plugin OAuth or `.env.local`).
2. **Third-party credentials not yet provisioned** — payment gateway (`PAYMENT_GATEWAY_KEY_ID/SECRET/WEBHOOK_SECRET`), SMS/WhatsApp/OTP, Email, Push notifications, and Google Maps API keys.
3. **Full production legal/compliance review required before launch** — FSSAI, labelling, consumer protection, DPDP privacy, GST/tax invoices, and any future stored-value wallet review.
4. **Load, E2E Playwright, and restore-drill testing** — run against staging Supabase Cloud once connected.

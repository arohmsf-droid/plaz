# 02. Database Schema Reference

All migrations reside in `supabase/migrations/` and run sequentially in PostgreSQL 15+ with `pgcrypto`, `postgis`, and `citext`.

## Table Inventory (34 Core Tables + 6 Supporting Tables)

### Identity, RBAC & KYC (`00002_identity_and_rbac.sql`)
1. `users` — Profile mirror of `auth.users`.
2. `user_roles` — Normalized RBAC role assignments (`plaz_role` enum).
3. `customers` — Customer accounts.
4. `customer_addresses` — PostGIS `GEOGRAPHY(POINT, 4326)` with GIST index.
5. `sellers` — Seller business profiles, FSSAI/GSTIN checks, PostGIS location, masked payout metadata.
6. `seller_documents` — KYC/compliance document references in private Storage, expiry tracking.
7. `seller_verifications` — Verification workflow state per seller and verification category.

### Catalog, Batches & Verification (`00003_catalog_and_verification.sql`)
8. `product_categories` — Hierarchical categories (`parent_id`), cold-chain & FSSAI flags.
9. `products` — Product definitions, dimensions, weight, cold-chain, pre-order/batch/subscription eligibility, `has_verified_organic_evidence`.
10. `product_images` — Ordered product media references.
11. `inventory` — Available/reserved counts and low-stock thresholds.
12. `product_batches` — Batch codes, harvest/mfg/expiry dates, pre-order windows, inspection status.
13. `quality_inspections` — Facility/product/batch inspections, JSON checklist, inspector notes, evidence paths.
14. `lab_reports` — Third-party accredited lab reports, parameters JSON, expiry & review workflow.
15. `verification_badges` — Master badge definitions & evidence flags.
- `awarded_verification_badges` *(supporting)* — Strict evidence-linked awards (`CHECK` requires evidence FK).

### Commerce, Subscriptions & Support (`00004_commerce_and_subscriptions.sql`)
16. `carts` — Customer shopping carts.
- `cart_items` *(supporting)* — Normalized cart lines.
- `subscription_plans` *(supporting)* — Free/paid customer & seller plan definitions.
17. `subscriptions` — Active customer, seller, and product subscriptions.
18. `orders` — Order header with immutable address snapshot and fee breakdown.
19. `order_items` — Line items linking seller, product, batch, commission, fee, and delivery share.
20. `subscription_orders` — Generated order cycles linked to `subscriptions`.
21. `reviews` — Verified purchase ratings and reviews.
22. `complaints` — Dispute/support ticket workflow.
23. `notifications` — Multi-channel user notifications (`in_app`, `email`, `sms`, `push`).

### Logistics & Delivery (`00005_logistics_and_delivery.sql`)
24. `collection_hubs` — PostGIS hub coordinates, cold storage flag, capacity.
25. `hub_inventory` — Items received/inspected/quarantined/dispatched at each hub.
26. `delivery_partners` — Partner profile, vehicle type, cold-box flag, PostGIS live location.
- `logistics_rate_rules` *(supporting)* — Configurable logistics pricing matrix.
27. `logistics_shipments` — Hub-to-hub shipments with weight/volumetric breakdown and cost split.
28. `delivery_assignments` — Pickup, transfer, and last-mile tasks with POD path and OTP flag.

### Commercial, Payments & Governance (`00006_commercial_and_audit.sql`)
29. `platform_fees` — Configurable customer/seller platform fees.
30. `seller_commissions` — Configurable seller/category commissions.
31. `payments` — Regulated gateway payment records (NO wallet balances).
32. `refunds` — Gateway refund workflow records.
33. `seller_settlements` — Periodic seller settlement statements & reconciliation.
- `financial_ledger_entries` *(supporting)* — Append-only immutable ledger entries.
- `system_settings` *(supporting)* — Key-value operational configuration.
34. `audit_logs` — Immutable append-only administrative & financial audit trail.

## PostGIS Indexes
GIST spatial indexes exist on:
- `customer_addresses.location`
- `sellers.location`
- `collection_hubs.location`
- `delivery_partners.last_location`
- `delivery_assignments.pod_location` (available for spatial queries)

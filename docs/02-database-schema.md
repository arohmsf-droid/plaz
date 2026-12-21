# 02. Database Schema Reference

All migrations reside in `supabase/migrations/` (`00001`–`00015`) and run sequentially in PostgreSQL 15+ with `pgcrypto`, `postgis`, and `citext`. `supabase/bootstrap_all.sql` is the generated concatenation of `00001`–`00015` followed by `supabase/seed/seed.sql`.

## Table Inventory (66 Tables in `public`, All RLS-Enabled)

### Identity, RBAC & KYC (`00002_identity_and_rbac.sql` — 7 tables)
1. `users` — Profile mirror of `auth.users`.
2. `user_roles` — Normalized RBAC role assignments (`plaz_role` enum including `hub_manager` and `verification_reviewer`).
3. `customers` — Customer accounts.
4. `customer_addresses` — PostGIS `GEOGRAPHY(POINT, 4326)` with GIST index.
5. `sellers` — Seller business profiles, FSSAI/GSTIN checks, PostGIS location, masked payout metadata.
6. `seller_documents` — KYC/compliance document references in private Storage, extended in `00015` with `bucket_name`, `document_scope`, `facility_id`, `premises_label`, `certification_scope`, `issuing_authority`, versioning, `sha256_checksum`, `scan_status`, `archived_at`, and legal restriction/erasure fields.
7. `seller_verifications` — Verification workflow state per seller and verification category.

### Catalog, Batches & Verification (`00003_catalog_and_verification.sql` — 9 tables)
8. `product_categories` — Hierarchical categories (`parent_id`), cold-chain & FSSAI flags.
9. `products` — Product definitions, dimensions, weight, cold-chain, pre-order/batch/subscription eligibility, `has_verified_organic_evidence`.
10. `product_images` — Product media references, extended in `00015` with staging vs published bucket/path separation, `thumbnail_path`, `image_role`, MIME/size/dimensions, `sha256_checksum`, `scan_status`, `review_status`, versioning, and `archived_at`.
11. `inventory` — Available/reserved counts and low-stock thresholds.
12. `product_batches` — Batch codes, harvest/mfg/expiry dates, pre-order windows, inspection status.
13. `quality_inspections` — Facility/product/batch inspections, JSON checklist, inspector notes, evidence paths, extended in `00015` with `facility_id` (composite FK to `seller_facilities`) and legal restriction/erasure fields.
14. `lab_reports` — Third-party accredited lab reports, extended in `00015` with `bucket_name`, `sample_id_label`, MIME/size, versioning, `sha256_checksum`, `scan_status`, `archived_at`, and legal restriction/erasure fields.
15. `verification_badges` — Master badge definitions & evidence flags.
16. `awarded_verification_badges` — Strict evidence-linked awards (`CHECK` requires evidence FK).

### Commerce, Subscriptions & Support (`00004_commerce_and_subscriptions.sql` — 10 tables)
17. `carts` — Customer shopping carts.
18. `cart_items` — Normalized cart lines.
19. `subscription_plans` — Free/paid customer & seller plan definitions.
20. `subscriptions` — Active customer, seller, and product subscriptions.
21. `orders` — Order header with immutable address snapshot and fee breakdown.
22. `order_items` — Line items linking seller, product, batch, commission, fee, and delivery share.
23. `subscription_orders` — Generated order cycles linked to `subscriptions`.
24. `reviews` — Verified purchase ratings and reviews.
25. `complaints` — Dispute/support ticket workflow.
26. `notifications` — Multi-channel user notifications (`in_app`, `email`, `sms`, `push`), protected by `00014` update guard.

### Logistics & Delivery (`00005_logistics_and_delivery.sql` — 6 tables)
27. `collection_hubs` — PostGIS hub coordinates, cold storage flag, capacity.
28. `hub_inventory` — Items received/inspected/quarantined/dispatched at each hub.
29. `delivery_partners` — Partner profile, vehicle type, cold-box flag, PostGIS live location.
30. `logistics_rate_rules` — Configurable logistics pricing matrix.
31. `logistics_shipments` — Hub-to-hub shipments with weight/volumetric breakdown and cost split.
32. `delivery_assignments` — Pickup, transfer, and last-mile tasks with POD path and OTP flag.

### Commercial, Payments & Governance (`00006_commercial_and_audit.sql` — 8 tables)
33. `platform_fees` — Configurable customer/seller platform fees.
34. `seller_commissions` — Configurable seller/category commissions.
35. `payments` — Regulated gateway payment records (NO wallet balances).
36. `refunds` — Gateway refund workflow records.
37. `seller_settlements` — Periodic seller settlement statements & reconciliation.
38. `financial_ledger_entries` — Append-only immutable ledger entries.
39. `system_settings` — Key-value operational configuration.
40. `audit_logs` — Immutable append-only administrative, financial, legal, and sensitive-media access audit trail.

### Master Brief Operational Extensions (`00011_master_brief_extensions.sql` — 21 tables)
41. `seller_agreements` — Versioned seller commercial/compliance agreements.
42. `product_tag_definitions` — Product-specific tag tier definitions (Base / Gold / Organic).
43. `product_tag_applications` — Seller tag applications tied to individual products.
44. `product_active_tags` — Currently active product-specific tags with expiry.
45. `product_tag_events` — Immutable tag grant/renewal/revocation events.
46. `offer_recurring_schedules` — Optional recurring offer schedule templates.
47. `seller_product_offers` — Dated daily offers with shared base-unit capacity.
48. `offer_pack_variants` — Pack size variants consuming shared base capacity.
49. `offer_capacity_reservations` — Concurrency-safe time-limited capacity reservations.
50. `offer_events` — Audit log of offer lifecycle transitions.
51. `order_fulfilment_groups` — Per-seller fulfilment groups & explicit acceptance deadlines.
52. `seller_acceptance_reminders` — SLA reminder tracking before recovery escalation.
53. `replacement_offers` — Rapid recovery replacement offers.
54. `product_recalls` — Product recall headers.
55. `recall_affected_items` — Affected order/batch recall mapping.
56. `knowledge_articles` — Role-scoped guidance & confidential internal SOPs.
57. `knowledge_acknowledgements` — User acknowledgement records for SOPs/guides.
58. `idempotency_keys` — Request idempotency tracking.
59. `maker_checker_approvals` — Dual-control approval workflow records.
60. `ai_decision_logs` — Traceability log for AI-assisted recommendations.
61. `background_jobs` — Async job queue (`storage_legal_erase`, `media_rescan`, notifications, etc.).

### Media, Verification Transparency & Legal Retention (`00015_media_storage_architecture.sql` — 5 tables)
62. `seller_facilities` — Farms, kitchens, production units, dairy units, slaughterhouses, storage, and packaging facilities with `UNIQUE (id, seller_id)` for composite ownership FKs.
63. `legacy_storage_inventory` — Snapshot inventory tracking pre-existing objects inside retired `00010` buckets (`preserved_readonly`, `migrated`, `verified_empty_retired`).
64. `seller_media` — Seller storefront, farm, crop, livestock/dairy, kitchen, machinery, hygiene, and facility media with versioning, scan/review status, disclosure flag, and legal restriction/erasure metadata.
65. `order_evidence` — Packing, dispatch, hub-receiving, POD, damage, complaint, and return/refund evidence with strict `<order_id>/<stage>/<uuid>.<ext>` path checks and mutual `order_id`/`shipment_id`/`assignment_id`/`complaint_id` validation.
66. `customer_disclosures` — Approved, redacted customer-facing disclosure copies stored privately under `verification-documents/<seller_id>/disclosures/` with composite facility ownership, scope integrity constraints, redaction/scan publish gates, and live source revalidation.

## PostGIS Indexes
GIST spatial indexes exist on:
- `customer_addresses.location`
- `sellers.location`
- `collection_hubs.location`
- `delivery_partners.last_location`
- `delivery_assignments.pod_location` (available for spatial queries)

## Hard-Delete Protection & Immutability Triggers
- `audit_logs` and `financial_ledger_entries` reject `UPDATE`/`DELETE`.
- `seller_documents`, `lab_reports`, `quality_inspections`, `seller_media`, `customer_disclosures`, and `order_evidence` reject hard `DELETE` via `trg_*_no_delete` triggers (`prevent_evidence_hard_delete()`). Use `archived_at` soft-archival or `legal_restrict_evidence()` / `legal_erase_evidence_pii()`.
- `trg_seller_documents_guard`, `trg_lab_reports_guard`, `trg_seller_media_guard`, and `trg_product_images_guard` prevent non-reviewers from forging `scan_status`, `review_status`/`status`, `published_*`, or overwriting approved evidence.
- `trg_*_sync_disc` triggers automatically revoke or expire linked `customer_disclosures` whenever a source record is rejected, revoked, expired, fails scanning, loses disclosability, or becomes legally restricted.

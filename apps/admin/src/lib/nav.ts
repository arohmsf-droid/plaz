export interface AdminNavItem {
  slug: string;
  label: string;
  href: string;
  icon: string;
  phase: string;
  summary: string;
  tables: string[];
  plannedFeatures: string[];
}

export interface AdminNavGroup {
  label: string;
  items: AdminNavItem[];
}

export const ADMIN_NAV_GROUPS: AdminNavGroup[] = [
  {
    label: 'Overview',
    items: [
      {
        slug: 'dashboard',
        label: 'Dashboard',
        href: '/admin',
        icon: 'layout-dashboard',
        phase: 'Phase 1',
        summary: 'Executive overview of verification, logistics, commercial posture, and live system readiness.',
        tables: ['audit_logs', 'sellers', 'products', 'orders'],
        plannedFeatures: ['Live KPI metrics after Supabase Cloud connection', 'Category launch readiness', 'Security & compliance posture'],
      },
    ],
  },
  {
    label: 'Marketplace',
    items: [
      {
        slug: 'sellers',
        label: 'Sellers',
        href: '/admin/sellers',
        icon: 'store',
        phase: 'Phase 2',
        summary: 'Seller onboarding, business profiles, approval workflow, and status controls.',
        tables: ['sellers', 'users', 'user_roles'],
        plannedFeatures: ['Seller registration review', 'Approval/suspension workflow', 'Storefront status tracking'],
      },
      {
        slug: 'kyc',
        label: 'KYC & Verification',
        href: '/admin/kyc',
        icon: 'file-check-2',
        phase: 'Phase 2',
        summary: 'Seller KYC document review using private signed Supabase Storage URLs.',
        tables: ['seller_documents', 'seller_verifications'],
        plannedFeatures: ['FSSAI/GSTIN/ID verification queue', 'Rejection reasons & resubmission', 'Expiry reminders'],
      },
      {
        slug: 'products',
        label: 'Products',
        href: '/admin/products',
        icon: 'package-check',
        phase: 'Phase 2',
        summary: 'Product approval, batch & shelf-life controls, and claim verification.',
        tables: ['products', 'product_images', 'inventory', 'product_batches'],
        plannedFeatures: ['Pre-publish compliance checks', 'Cold-chain flag enforcement', 'No unverified organic claims'],
      },
      {
        slug: 'categories',
        label: 'Categories',
        href: '/admin/categories',
        icon: 'folder-tree',
        phase: 'Phase 2',
        summary: 'Hierarchical category and subcategory management (Snacks, Dairy, Meat, Produce, and future expansion).',
        tables: ['product_categories'],
        plannedFeatures: ['Nested subcategory builder', 'Per-category FSSAI & cold-chain flags', 'Sort order management'],
      },
    ],
  },
  {
    label: 'Quality & Trust',
    items: [
      {
        slug: 'inspections',
        label: 'Quality Inspections',
        href: '/admin/inspections',
        icon: 'clipboard-check',
        phase: 'Phase 2',
        summary: 'Facility, product, and batch inspections with checklists and inspector notes.',
        tables: ['quality_inspections'],
        plannedFeatures: ['Inspector assignment', 'Hygiene/process scoring checklists', 'Evidence photo attachments'],
      },
      {
        slug: 'lab-reports',
        label: 'Lab Reports',
        href: '/admin/lab-reports',
        icon: 'flask-conical',
        phase: 'Phase 2',
        summary: 'Accredited third-party laboratory testing evidence and expiry management.',
        tables: ['lab_reports'],
        plannedFeatures: ['NABL lab metadata verification', 'Tested parameters viewer', 'Automated expiry alerts'],
      },
      {
        slug: 'compliance',
        label: 'FSSAI & Compliance',
        href: '/admin/compliance',
        icon: 'shield-alert',
        phase: 'Phase 2',
        summary: 'Regulatory compliance tracker for FSSAI licenses and upcoming document expiries.',
        tables: ['seller_documents', 'sellers'],
        plannedFeatures: ['30/14/7 day expiry calendar', 'Auto-flagging expired licenses', 'Compliance audit export'],
      },
      {
        slug: 'badges',
        label: 'Verification Badges',
        href: '/admin/badges',
        icon: 'badge-check',
        phase: 'Phase 2',
        summary: 'Evidence-gated PLAZ badge catalog and active seller/product badge awards.',
        tables: ['verification_badges', 'awarded_verification_badges'],
        plannedFeatures: ['Strict evidence linking check', 'Validity period tracking', 'Revocation with audit reason'],
      },
      {
        slug: 'product-tags',
        label: 'Product Tags (B/G/O)',
        href: '/admin/product-tags',
        icon: 'badge-check',
        phase: 'Master Brief §4',
        summary: 'Product-specific Base, Gold, and Organic verification tags with append-only removal history.',
        tables: ['product_tag_definitions', 'product_tag_applications', 'product_active_tags', 'product_tag_events'],
        plannedFeatures: ['Product-specific (never seller-wide)', 'Tag removal preserves listing if legally eligible', 'Independent Organic evidence'],
      },
      {
        slug: 'recalls',
        label: 'Recalls & Quarantine',
        href: '/admin/recalls',
        icon: 'shield-alert',
        phase: 'Master Brief §5',
        summary: 'Batch recall initiation, affected inventory/order identification, customer notifications & resolution.',
        tables: ['product_recalls', 'recall_affected_items', 'product_batches'],
        plannedFeatures: ['Batch quarantine tracking', 'Affected order lookup', 'Refund/replacement resolution'],
      },
    ],
  },
  {
    label: 'Operations',
    items: [
      {
        slug: 'orders',
        label: 'Orders & Tracking',
        href: '/admin/orders',
        icon: 'shopping-bag',
        phase: 'Phase 5',
        summary: 'End-to-end order lifecycle tracking across standard, pre-order, batch, and subscription orders.',
        tables: ['orders', 'order_items', 'order_fulfilment_groups'],
        plannedFeatures: ['Multi-seller order breakdown', 'Live status timeline', 'Exception handling'],
      },
      {
        slug: 'offers',
        label: 'Daily Offers & Capacity',
        href: '/admin/offers',
        icon: 'shopping-bag',
        phase: 'Master Brief §6',
        summary: 'Dated seller offers, pack-variant base-unit conversion, atomic capacity reservations & cutoffs.',
        tables: ['seller_product_offers', 'offer_pack_variants', 'offer_capacity_reservations', 'offer_recurring_schedules'],
        plannedFeatures: ['Atomic reserve_offer_capacity RPC', 'No silent unused-capacity rollover', 'Next-day continuation prompt'],
      },
      {
        slug: 'recovery',
        label: 'Rapid Recovery (5–10m)',
        href: '/admin/recovery',
        icon: 'truck',
        phase: 'Master Brief §7–8',
        summary: 'Overdue seller acceptance escalations, parallel replacement requests & 7-rule equivalence engine.',
        tables: ['order_fulfilment_groups', 'seller_acceptance_reminders', 'replacement_offers'],
        plannedFeatures: ['0–1m alert, 1–3m match, 3–5m parallel offer', 'No silent downgrade or price increase', 'Customer consent enforcement'],
      },
      {
        slug: 'hubs',
        label: 'Collection Hubs',
        href: '/admin/hubs',
        icon: 'warehouse',
        phase: 'Phase 5',
        summary: 'PostGIS-enabled origin, transit, and destination collection hub network.',
        tables: ['collection_hubs', 'hub_inventory'],
        plannedFeatures: ['Cold-storage capacity monitoring', 'Inbound receiving & sorting queue', 'Geo-coverage mapping'],
      },
      {
        slug: 'logistics',
        label: 'Logistics & Rates',
        href: '/admin/logistics',
        icon: 'truck',
        phase: 'Phase 5',
        summary: 'Configurable hub-and-spoke pricing engine for same-city, same-state, and interstate shipments.',
        tables: ['logistics_rate_rules', 'logistics_shipments'],
        plannedFeatures: ['Weight & volumetric rate rules', 'Subsidy/seller/customer cost splits', 'Carrier shipment tracking'],
      },
      {
        slug: 'delivery-partners',
        label: 'Delivery Partners',
        href: '/admin/delivery-partners',
        icon: 'bike',
        phase: 'Phase 7',
        summary: 'Fleet onboarding, availability, assignments, and proof-of-delivery monitoring.',
        tables: ['delivery_partners', 'delivery_assignments'],
        plannedFeatures: ['Partner KYC & cold-box verification', 'Pickup & last-mile dispatch', 'POD review'],
      },
    ],
  },
  {
    label: 'Commercial',
    items: [
      {
        slug: 'commercial',
        label: 'Fees & Commissions',
        href: '/admin/commercial',
        icon: 'percent',
        phase: 'Phase 6',
        summary: 'Configurable customer/seller platform fees and category/seller commission rules.',
        tables: ['platform_fees', 'seller_commissions'],
        plannedFeatures: ['Fixed & percentage rules', 'Min/max fee caps', 'Effective date scheduling'],
      },
      {
        slug: 'settlements',
        label: 'Settlements',
        href: '/admin/settlements',
        icon: 'landmark',
        phase: 'Phase 6',
        summary: 'Seller payout calculation, reconciliation ledger, refunds, and gateway references.',
        tables: ['seller_settlements', 'financial_ledger_entries', 'payments', 'refunds'],
        plannedFeatures: ['Immutable ledger reconciliation', 'Approval & payout tracking', 'Refund adjustments'],
      },
      {
        slug: 'subscriptions',
        label: 'Subscriptions',
        href: '/admin/subscriptions',
        icon: 'repeat',
        phase: 'Phase 6',
        summary: 'Free and paid customer, seller, and product subscription plans.',
        tables: ['subscription_plans', 'subscriptions', 'subscription_orders'],
        plannedFeatures: ['Tier & benefit configuration', 'Cycle order monitoring', 'Churn & renewal metrics'],
      },
    ],
  },
  {
    label: 'Customers & Governance',
    items: [
      {
        slug: 'customers',
        label: 'Customers',
        href: '/admin/customers',
        icon: 'users',
        phase: 'Phase 4',
        summary: 'Customer directory, saved addresses, order history, and account controls.',
        tables: ['customers', 'customer_addresses'],
        plannedFeatures: ['Customer search & support context', 'Address & serviceability lookup', 'Account suspension controls'],
      },
      {
        slug: 'disputes',
        label: 'Reviews & Disputes',
        href: '/admin/disputes',
        icon: 'message-square-warning',
        phase: 'Phase 4',
        summary: 'Customer reviews moderation, complaints, and dispute resolution workflow.',
        tables: ['reviews', 'complaints'],
        plannedFeatures: ['Ticket SLA priority queues', 'Seller escalation workflow', 'Resolution & refund linkage'],
      },
      {
        slug: 'reports',
        label: 'Reports & Analytics',
        href: '/admin/reports',
        icon: 'bar-chart-3',
        phase: 'Phase 6',
        summary: 'Operational, verification, logistics cost, and revenue analytics exports.',
        tables: ['orders', 'financial_ledger_entries', 'logistics_shipments'],
        plannedFeatures: ['Margin & subsidy analytics', 'Hub throughput reports', 'CSV export'],
      },
      {
        slug: 'audit-logs',
        label: 'Audit Logs',
        href: '/admin/audit-logs',
        icon: 'scroll-text',
        phase: 'Phase 2',
        summary: 'Immutable append-only trail of sensitive administrative and financial actions.',
        tables: ['audit_logs'],
        plannedFeatures: ['Filter by actor, table, and action', 'Before/after JSON diff viewer', 'Compliance export'],
      },
      {
        slug: 'settings',
        label: 'System Settings',
        href: '/admin/settings',
        icon: 'settings',
        phase: 'Phase 2',
        summary: 'Platform-wide non-secret operational configuration and feature flags.',
        tables: ['system_settings'],
        plannedFeatures: ['Verification expiry alert windows', 'Volumetric divisor defaults', 'Wallet lock status indicator'],
      },
      {
        slug: 'knowledge',
        label: 'Knowledge Centre',
        href: '/admin/knowledge',
        icon: 'scroll-text',
        phase: 'Master Brief §13',
        summary: 'Role-aware articles, FAQs, checklists & confidential internal SOPs with acknowledgement tracking.',
        tables: ['knowledge_articles', 'knowledge_acknowledgements'],
        plannedFeatures: ['Public vs internal SOP RLS separation', 'Mandatory reading tracking', 'Source-linked AI answers only'],
      },
      {
        slug: 'approvals',
        label: 'Maker-Checker',
        href: '/admin/approvals',
        icon: 'file-check-2',
        phase: 'Master Brief §14',
        summary: 'Dual-approval queue for high-impact refunds, payouts, tag revocations, and capacity overrides.',
        tables: ['maker_checker_approvals', 'ai_decision_logs', 'background_jobs'],
        plannedFeatures: ['Approver != requester DB check', 'AI advisory audit log', 'Background job monitoring'],
      },
    ],
  },
];

export function findNavItemBySlug(slug: string): AdminNavItem | undefined {
  for (const group of ADMIN_NAV_GROUPS) {
    const match = group.items.find((item) => item.slug === slug);
    if (match) return match;
  }
  return undefined;
}

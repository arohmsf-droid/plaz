import { notFound } from 'next/navigation';
import Link from 'next/link';
import { ArrowLeft, CheckCircle2, Database } from 'lucide-react';
import { findNavItemBySlug } from '@/lib/nav';
import { LogisticsSimulator } from '@/components/LogisticsSimulator';
import { CommercialSimulator } from '@/components/CommercialSimulator';
import { BadgeEligibilityChecker } from '@/components/BadgeEligibilityChecker';
import { ReplacementSimulator } from '@/components/ReplacementSimulator';
import { OfferCapacitySimulator } from '@/components/OfferCapacitySimulator';
import { DocumentViewerPanel } from '@/components/DocumentViewerDrawer';
import { AdminDeliveryComplaintsPanel } from '@/components/AdminDeliveryComplaintsPanel';
import { AdminHubServiceabilityPanel } from '@/components/AdminHubServiceabilityPanel';
import { AdminFinanceOverviewPanel } from '@/components/AdminFinanceOverviewPanel';
import { AdminFulfilmentExceptionsPanel } from '@/components/AdminFulfilmentExceptionsPanel';
import { AdminKycReviewPanel } from '@/components/AdminKycReviewPanel';
import { AdminLogisticsOpsPanel } from '@/components/AdminLogisticsOpsPanel';
import { AdminPartnerReviewPanel } from '@/components/AdminPartnerReviewPanel';
import { AdminPaymentsControlPanel } from '@/components/AdminPaymentsControlPanel';
import { AdminProductApprovalPanel } from '@/components/AdminProductApprovalPanel';
import { AdminReconciliationPanel } from '@/components/AdminReconciliationPanel';
import { AdminSellerReviewPanel } from '@/components/AdminSellerReviewPanel';
import { LiveTableBrowser } from '@/components/LiveTableBrowser';
import { AdminOperationsPanel } from '@/components/AdminOperationsPanel';

const TABLE_VIEWS: Record<
  string,
  {
    table: string;
    columns: string[];
    action?: { column: string; approveValue: string; rejectValue: string };
  }
> = {
  sellers: {
    table: 'sellers',
    columns: ['id', 'business_name', 'city', 'state', 'postal_code', 'fssai_license_number', 'status', 'lifecycle_status'],
  },
  kyc: {
    table: 'seller_documents',
    columns: [
      'id',
      'seller_id',
      'document_type',
      'document_scope',
      'scan_status',
      'status',
      'rejection_reason',
      'expires_at',
    ],
  },
  products: {
    table: 'products',
    columns: [
      'id',
      'name',
      'sku',
      'base_price_inr',
      'requires_cold_chain',
      'approval_status',
      'lifecycle_status',
      'is_active',
      'requires_rereview',
    ],
  },
  categories: {
    table: 'product_categories',
    columns: ['id', 'name', 'slug', 'requires_cold_chain', 'requires_fssai', 'is_active'],
  },
  inspections: {
    table: 'quality_inspections',
    columns: ['id', 'target_type', 'verification_category', 'result', 'score', 'expires_at'],
    action: { column: 'result', approveValue: 'passed', rejectValue: 'failed' },
  },
  'lab-reports': {
    table: 'lab_reports',
    columns: ['id', 'lab_name', 'report_number', 'reported_at', 'expires_at', 'status'],
    action: { column: 'status', approveValue: 'approved', rejectValue: 'rejected' },
  },
  compliance: {
    table: 'seller_documents',
    columns: ['id', 'document_type', 'document_number', 'expires_at', 'status'],
  },
  badges: {
    table: 'verification_badges',
    columns: ['id', 'code', 'name', 'category', 'validity_days', 'is_active'],
  },
  orders: {
    table: 'orders',
    columns: ['id', 'order_number', 'order_type', 'status', 'grand_total_inr', 'created_at'],
  },
  hubs: {
    table: 'collection_hubs',
    columns: ['id', 'code', 'name', 'hub_type', 'city', 'state', 'has_cold_storage', 'capacity_kg'],
  },
  logistics: {
    table: 'logistics_rate_rules',
    columns: ['id', 'name', 'scope', 'base_fee_inr', 'per_kg_rate_inr', 'plaz_subsidy_ratio', 'is_active'],
  },
  'delivery-partners': {
    table: 'delivery_partners',
    columns: ['id', 'partner_code', 'partner_type', 'vehicle_type', 'has_cold_box', 'status', 'is_available'],
  },
  commercial: {
    table: 'platform_fees',
    columns: ['id', 'name', 'target', 'fee_type', 'value', 'is_active'],
  },
  settlements: {
    table: 'seller_settlements',
    columns: ['id', 'settlement_number', 'period_start', 'period_end', 'net_payout_inr', 'status'],
    action: { column: 'status', approveValue: 'approved', rejectValue: 'on_hold' },
  },
  subscriptions: {
    table: 'subscription_plans',
    columns: ['id', 'code', 'name', 'audience', 'billing_interval', 'price_inr', 'is_active'],
  },
  customers: {
    table: 'customers',
    columns: ['id', 'user_id', 'default_city', 'default_state', 'status'],
    action: { column: 'status', approveValue: 'active', rejectValue: 'suspended' },
  },
  disputes: {
    table: 'complaints',
    columns: ['id', 'ticket_number', 'category', 'priority', 'subject', 'status'],
  },
  reports: {
    table: 'financial_ledger_entries',
    columns: ['id', 'entry_type', 'direction', 'account_scope', 'amount_inr', 'created_at'],
  },
  'audit-logs': {
    table: 'audit_logs',
    columns: ['id', 'action', 'entity_table', 'entity_id', 'actor_user_id', 'created_at'],
  },
  settings: {
    table: 'system_settings',
    columns: ['key', 'value_json', 'description', 'is_public'],
  },
  'product-tags': {
    table: 'product_active_tags',
    columns: ['id', 'product_id', 'tag_tier', 'evidence_ref_summary', 'expires_at', 'is_active'],
  },
  offers: {
    table: 'seller_product_offers',
    columns: ['id', 'fulfilment_date', 'base_unit', 'total_capacity_base', 'reserved_capacity_base', 'confirmed_capacity_base', 'status'],
  },
  recovery: {
    table: 'order_fulfilment_groups',
    columns: ['id', 'order_id', 'seller_id', 'acceptance_status', 'allow_auto_replacement', 'seller_acceptance_deadline'],
  },
  recalls: {
    table: 'product_recalls',
    columns: ['id', 'recall_code', 'product_id', 'severity', 'status', 'created_at'],
  },
  knowledge: {
    table: 'knowledge_articles',
    columns: ['id', 'slug', 'title', 'content_type', 'is_confidential_internal', 'status', 'version'],
  },
  approvals: {
    table: 'maker_checker_approvals',
    columns: ['id', 'action_type', 'entity_table', 'requested_by', 'approved_by', 'status'],
  },
  disclosures: {
    table: 'customer_disclosures',
    columns: ['id', 'display_title', 'source_table', 'source_scope', 'scan_status', 'redaction_confirmed', 'status', 'expiry_date'],
  },
  'seller-media': {
    table: 'seller_media',
    columns: ['id', 'seller_id', 'facility_id', 'category', 'scan_status', 'review_status', 'is_public_disclosable', 'version'],
  },
};

interface SectionPageProps {
  params: Promise<{ section: string }>;
}

export default async function AdminSectionPage({ params }: SectionPageProps) {
  const { section } = await params;
  const item = findNavItemBySlug(section);

  if (!item || item.slug === 'dashboard') {
    notFound();
  }

  const tableConfig = TABLE_VIEWS[item.slug];

  return (
    <div className="space-y-6">
      <div>
        <Link
          href="/admin"
          className="mb-3 inline-flex items-center gap-1.5 text-xs font-medium text-sky-300 hover:text-sky-200"
        >
          <ArrowLeft className="h-3.5 w-3.5" />
          Back to Dashboard
        </Link>
        <h1 className="text-2xl font-semibold tracking-tight text-white">{item.label}</h1>
        <p className="mt-1.5 max-w-2xl text-sm text-slate-400">{item.summary}</p>
      </div>

      {item.slug === 'logistics' && <LogisticsSimulator />}
      {item.slug === 'commercial' && <CommercialSimulator />}
      {item.slug === 'badges' && <BadgeEligibilityChecker />}
      {item.slug === 'recovery' && (
        <div className="space-y-4">
          <AdminFulfilmentExceptionsPanel />
          <ReplacementSimulator />
        </div>
      )}
      {item.slug === 'offers' && <OfferCapacitySimulator />}
      {item.slug === 'sellers' && (
        <div className="space-y-4">
          <AdminSellerReviewPanel />
          <DocumentViewerPanel defaultTargetType="seller_document" />
        </div>
      )}
      {item.slug === 'kyc' && (
        <div className="space-y-4">
          <AdminKycReviewPanel />
          <DocumentViewerPanel defaultTargetType="seller_document" />
        </div>
      )}
      {item.slug === 'lab-reports' && <DocumentViewerPanel defaultTargetType="lab_report" />}
      {item.slug === 'disclosures' && <DocumentViewerPanel defaultTargetType="customer_disclosure" />}
      {item.slug === 'seller-media' && <DocumentViewerPanel defaultTargetType="seller_media" />}
      {item.slug === 'products' && (
        <div className="space-y-4">
          <AdminProductApprovalPanel />
          <DocumentViewerPanel defaultTargetType="product_staging" />
        </div>
      )}
      {item.slug === 'orders' && (
        <div className="space-y-4">
          <AdminLogisticsOpsPanel mode="dispatch" />
          <DocumentViewerPanel defaultTargetType="order_evidence" />
        </div>
      )}
      {item.slug === 'hubs' && (
        <div className="space-y-4">
          <AdminLogisticsOpsPanel mode="hub" />
          <AdminHubServiceabilityPanel />
        </div>
      )}
      {item.slug === 'disputes' && <AdminDeliveryComplaintsPanel />}
      {item.slug === 'delivery-partners' && <AdminPartnerReviewPanel />}
      {item.slug === 'settlements' && <AdminFinanceOverviewPanel />}
      {item.slug === 'reports' && (
        <div className="space-y-4">
          <AdminPaymentsControlPanel />
          <AdminReconciliationPanel />
        </div>
      )}

      <AdminOperationsPanel section={item.slug} />

      {tableConfig && (
        <LiveTableBrowser
          tableName={tableConfig.table}
          columns={tableConfig.columns}
          allowStatusAction={tableConfig.action}
        />
      )}

      <div className="grid gap-6 md:grid-cols-2">
        <div className="plaz-panel p-5">
          <div className="mb-3 flex items-center gap-2 text-sm font-semibold text-white">
            <Database className="h-4 w-4 text-sky-400" />
            <span>Backed Database Tables</span>
          </div>
          <div className="flex flex-wrap gap-2">
            {item.tables.map((table) => (
              <code
                key={table}
                className="rounded-md border border-white/10 bg-plaz-navy-950/70 px-2.5 py-1 text-xs text-sky-200"
              >
                public.{table}
              </code>
            ))}
          </div>
        </div>

        <div className="plaz-panel p-5">
          <h2 className="mb-3 text-sm font-semibold text-white">Module Capabilities</h2>
          <ul className="space-y-2">
            {item.plannedFeatures.map((feature) => (
              <li key={feature} className="flex items-start gap-2.5 text-xs text-slate-300">
                <CheckCircle2 className="mt-0.5 h-3.5 w-3.5 shrink-0 text-emerald-400" />
                <span>{feature}</span>
              </li>
            ))}
          </ul>
        </div>
      </div>
    </div>
  );
}

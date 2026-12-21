export type VerificationCategory =
  | 'fssai_regulatory'
  | 'lab_testing'
  | 'plaz_hygiene_process'
  | 'supplier_traceability';

export type VerificationStatus =
  | 'pending'
  | 'under_review'
  | 'approved'
  | 'rejected'
  | 'expired'
  | 'revoked';

export type InspectionTargetType = 'seller_facility' | 'product' | 'product_batch';

export type InspectionResult = 'pending' | 'passed' | 'conditional_pass' | 'failed';

export interface VerificationBadgeDefinition {
  id: string;
  code: string;
  name: string;
  category: VerificationCategory;
  description: string;
  requiresLabReport: boolean;
  requiresFacilityInspection: boolean;
  requiresRegulatoryDocument: boolean;
  validityDays: number;
  isActive: boolean;
}

export interface BadgeEvidenceSummary {
  hasApprovedRegulatoryDoc: boolean;
  hasApprovedLabReport: boolean;
  hasPassedInspection: boolean;
  hasVerifiedTraceability: boolean;
  evidenceExpiresAt: string | null;
}

export interface BadgeEligibilityResult {
  eligible: boolean;
  missingRequirements: string[];
}

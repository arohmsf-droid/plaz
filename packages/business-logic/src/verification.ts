import type {
  BadgeEligibilityResult,
  BadgeEvidenceSummary,
  VerificationBadgeDefinition,
} from '@plaz/types';

/**
 * Enforces PLAZ quality policy: verification badges (and claims like lab-tested,
 * organic, or pesticide-free) may ONLY be awarded when all required verified
 * evidence exists and has not expired.
 */
export function evaluateBadgeEligibility(
  badge: VerificationBadgeDefinition,
  evidence: BadgeEvidenceSummary,
  referenceDate: Date = new Date(),
): BadgeEligibilityResult {
  const missingRequirements: string[] = [];

  if (!badge.isActive) {
    missingRequirements.push('Badge definition is currently inactive.');
  }

  if (badge.requiresRegulatoryDocument && !evidence.hasApprovedRegulatoryDoc) {
    missingRequirements.push('Approved regulatory/FSSAI documentation is required.');
  }

  if (badge.requiresLabReport && !evidence.hasApprovedLabReport) {
    missingRequirements.push('Approved third-party lab report is required.');
  }

  if (badge.requiresFacilityInspection && !evidence.hasPassedInspection) {
    missingRequirements.push('Passed PLAZ facility/process inspection is required.');
  }

  if (badge.category === 'supplier_traceability' && !evidence.hasVerifiedTraceability) {
    missingRequirements.push('Verified supplier traceability record is required.');
  }

  if (evidence.evidenceExpiresAt) {
    const expiry = new Date(evidence.evidenceExpiresAt);
    if (Number.isNaN(expiry.getTime()) || expiry.getTime() <= referenceDate.getTime()) {
      missingRequirements.push('Supporting verification evidence has expired.');
    }
  }

  return {
    eligible: missingRequirements.length === 0,
    missingRequirements,
  };
}

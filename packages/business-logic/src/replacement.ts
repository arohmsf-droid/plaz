import type { ProductTagTier } from '@plaz/types';

export interface OriginalOrderRequirement {
  productId: string;
  requiredTagTier: ProductTagTier | null;
  requiresOrganicEvidence: boolean;
  customerPriceInr: number;
  quantity: number;
  packLabel: string;
  isExactSpecMatchRequired: boolean;
  committedFulfilmentDate: string; // YYYY-MM-DD
  customerConsentedAutoReplace: boolean;
}

export interface ReplacementCandidate {
  sellerId: string;
  offerId: string;
  isSellerApprovedAndServiceable: boolean;
  isExactProductSpecMatch: boolean;
  activeTags: ProductTagTier[];
  hasValidOrganicEvidence: boolean;
  priceInr: number;
  availableUnitsForPack: number;
  packLabel: string;
  supportsExactCustomPack: boolean;
  fulfilmentDate: string; // YYYY-MM-DD
  sellerExplicitlyAccepted: boolean;
  reliabilityScore: number; // 0..100
  avgAcceptanceMinutes: number;
  isCustomPackFriendly: boolean;
  estimatedLogisticsCostInr: number;
}

export interface ReplacementEligibilityResult {
  canAutoReplace: boolean;
  requiresCustomerApproval: boolean;
  blockingReasons: string[];
  approvalReasons: string[];
}

/**
 * Enforces PLAZ Master Brief §8 — ALL 7 mandatory rules for automatic equivalent-seller
 * replacement. NOTE: Organic is a separately substantiated claim, NEVER treated as an
 * automatic upgrade/downgrade substitute for Gold or vice versa.
 */
export function evaluateEquivalentReplacement(
  req: OriginalOrderRequirement,
  cand: ReplacementCandidate,
): ReplacementEligibilityResult {
  const blockingReasons: string[] = [];
  const approvalReasons: string[] = [];

  if (!req.customerConsentedAutoReplace) {
    blockingReasons.push('Customer did not opt in to automatic seller replacement at checkout.');
  }

  if (!cand.isSellerApprovedAndServiceable) {
    blockingReasons.push('Candidate seller is not approved/serviceable for this destination.');
  }

  if (!cand.sellerExplicitlyAccepted) {
    blockingReasons.push('Candidate seller has not explicitly accepted within the recovery window.');
  }

  if (cand.availableUnitsForPack < req.quantity) {
    blockingReasons.push('Candidate seller has insufficient uncommitted capacity.');
  }

  // Rule 1: Product specification equivalence
  if (!cand.isExactProductSpecMatch) {
    approvalReasons.push('Product specifications differ from the ordered item.');
  }

  // Rule 2: Never downgrade verification tag. Organic MUST have its own valid evidence.
  if (req.requiresOrganicEvidence && !cand.hasValidOrganicEvidence) {
    blockingReasons.push('Organic claim cannot be replaced without valid independent organic evidence.');
  }

  if (req.requiredTagTier === 'gold' && !cand.activeTags.includes('gold')) {
    blockingReasons.push('Cannot downgrade a Gold-tagged product to a non-Gold replacement.');
  }

  if (
    req.requiredTagTier === 'base' &&
    !cand.activeTags.includes('base') &&
    !cand.activeTags.includes('gold')
  ) {
    blockingReasons.push('Candidate lacks at least Base product verification tag.');
  }

  // Rule 3: Same price, quantity, and pack (or approved custom pack)
  if (cand.priceInr > req.customerPriceInr) {
    approvalReasons.push('Replacement price is higher than the customer ordered price.');
  }

  if (cand.packLabel !== req.packLabel && !cand.supportsExactCustomPack) {
    approvalReasons.push('Replacement pack size differs from the ordered pack.');
  }

  // Rule 4: Same or earlier fulfilment date
  if (cand.fulfilmentDate > req.committedFulfilmentDate) {
    approvalReasons.push('Replacement fulfilment date is later than committed date.');
  }

  const canAutoReplace = blockingReasons.length === 0 && approvalReasons.length === 0;
  const requiresCustomerApproval = blockingReasons.length === 0 && approvalReasons.length > 0;

  return {
    canAutoReplace,
    requiresCustomerApproval,
    blockingReasons,
    approvalReasons,
  };
}

/**
 * Ranks eligible replacement candidates (§8): exact matches first, then reliability,
 * response speed, custom-pack friendliness bonus, and lower logistics cost.
 */
export function rankReplacementCandidates(
  req: OriginalOrderRequirement,
  candidates: ReplacementCandidate[],
): Array<{ candidate: ReplacementCandidate; score: number }> {
  return candidates
    .map((c) => {
      const exactBonus = c.isExactProductSpecMatch ? 1000 : 0;
      const customPackBonus = c.isCustomPackFriendly ? 25 : 0;
      const speedScore = Math.max(0, 60 - c.avgAcceptanceMinutes);
      const costPenalty = c.estimatedLogisticsCostInr * 0.1;
      const score = Math.round((exactBonus + c.reliabilityScore * 2 + speedScore + customPackBonus - costPenalty) * 100) / 100;
      return { candidate: c, score };
    })
    .filter(({ candidate }) => {
      const r = evaluateEquivalentReplacement(req, { ...candidate, sellerExplicitlyAccepted: true });
      return r.blockingReasons.length === 0;
    })
    .sort((a, b) => b.score - a.score);
}

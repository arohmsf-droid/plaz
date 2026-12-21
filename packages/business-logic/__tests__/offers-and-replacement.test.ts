import { describe, expect, it } from 'vitest';
import {
  buildProductionSheetRollup,
  convertPackUnitsToBase,
  evaluateEquivalentReplacement,
  evaluateOfferReservation,
  rankReplacementCandidates,
  type OriginalOrderRequirement,
  type ReplacementCandidate,
} from '../src';

describe('dated offers & pack conversion (§6)', () => {
  it('converts pack variants into common base unit', () => {
    expect(convertPackUnitsToBase(0.25, 3)).toBe(0.75);
    expect(convertPackUnitsToBase(0.5, 4)).toBe(2);
  });

  it('blocks checkout at exact customer order deadline even with remaining capacity', () => {
    const res = evaluateOfferReservation(
      {
        status: 'open',
        baseUnit: 'kg',
        totalCapacityBase: 20,
        reservedCapacityBase: 5,
        confirmedCapacityBase: 5,
        customerOrderDeadlineIso: '2026-12-21T14:00:00Z',
      },
      { packSizeBase: 0.5, unitsRequested: 2, minOrderQty: 1, maxOrderQty: 10 },
      new Date('2026-12-21T14:00:00Z'),
    );
    expect(res.allowed).toBe(false);
    expect(res.reason).toContain('deadline');
  });

  it('blocks overselling beyond remaining capacity', () => {
    const res = evaluateOfferReservation(
      {
        status: 'open',
        baseUnit: 'kg',
        totalCapacityBase: 5,
        reservedCapacityBase: 4,
        confirmedCapacityBase: 0.5,
        customerOrderDeadlineIso: '2026-12-22T14:00:00Z',
      },
      { packSizeBase: 0.5, unitsRequested: 2, minOrderQty: 1, maxOrderQty: 10 },
      new Date('2026-12-21T10:00:00Z'),
    );
    expect(res.allowed).toBe(false);
    expect(res.remainingBase).toBe(0.5);
    expect(res.requiredBase).toBe(1);
  });

  it('aggregates seller production sheet by pack variant and base total', () => {
    const sheet = buildProductionSheetRollup([
      { variantLabel: '250g pack', packSizeBase: 0.25, units: 4 },
      { variantLabel: '500g pack', packSizeBase: 0.5, units: 3 },
      { variantLabel: '250g pack', packSizeBase: 0.25, units: 2 },
    ]);
    expect(sheet.totalBaseQuantity).toBe(3);
    expect(sheet.byVariant['250g pack']).toEqual({ units: 6, totalBase: 1.5 });
    expect(sheet.byVariant['500g pack']).toEqual({ units: 3, totalBase: 1.5 });
  });
});

describe('7-rule equivalent seller replacement engine (§8)', () => {
  const baseReq: OriginalOrderRequirement = {
    productId: 'prod-1',
    requiredTagTier: 'gold',
    requiresOrganicEvidence: true,
    customerPriceInr: 250,
    quantity: 2,
    packLabel: '500g',
    isExactSpecMatchRequired: true,
    committedFulfilmentDate: '2026-12-22',
    customerConsentedAutoReplace: true,
  };

  const perfectCand: ReplacementCandidate = {
    sellerId: 'seller-b',
    offerId: 'offer-b',
    isSellerApprovedAndServiceable: true,
    isExactProductSpecMatch: true,
    activeTags: ['base', 'gold', 'organic'],
    hasValidOrganicEvidence: true,
    priceInr: 250,
    availableUnitsForPack: 10,
    packLabel: '500g',
    supportsExactCustomPack: false,
    fulfilmentDate: '2026-12-22',
    sellerExplicitlyAccepted: true,
    reliabilityScore: 95,
    avgAcceptanceMinutes: 4,
    isCustomPackFriendly: true,
    estimatedLogisticsCostInr: 40,
  };

  it('allows automatic replacement only when all 7 rules pass', () => {
    const res = evaluateEquivalentReplacement(baseReq, perfectCand);
    expect(res.canAutoReplace).toBe(true);
    expect(res.requiresCustomerApproval).toBe(false);
    expect(res.blockingReasons).toEqual([]);
  });

  it('blocks silent downgrade from Gold or missing organic evidence', () => {
    const res = evaluateEquivalentReplacement(baseReq, {
      ...perfectCand,
      activeTags: ['base'],
      hasValidOrganicEvidence: false,
    });
    expect(res.canAutoReplace).toBe(false);
    expect(res.blockingReasons.some((r) => r.includes('Gold'))).toBe(true);
    expect(res.blockingReasons.some((r) => r.includes('Organic'))).toBe(true);
  });

  it('requires explicit customer approval if price or fulfilment date differs', () => {
    const res = evaluateEquivalentReplacement(baseReq, {
      ...perfectCand,
      priceInr: 270,
      fulfilmentDate: '2026-12-23',
    });
    expect(res.canAutoReplace).toBe(false);
    expect(res.requiresCustomerApproval).toBe(true);
    expect(res.approvalReasons.length).toBe(2);
  });

  it('blocks automatic replacement when customer did not consent at checkout', () => {
    const res = evaluateEquivalentReplacement(
      { ...baseReq, customerConsentedAutoReplace: false },
      perfectCand,
    );
    expect(res.canAutoReplace).toBe(false);
    expect(res.blockingReasons[0]).toContain('opt in');
  });

  it('ranks custom-pack friendly reliable exact matches highest', () => {
    const ranked = rankReplacementCandidates(baseReq, [
      { ...perfectCand, sellerId: 's-slow', reliabilityScore: 70, avgAcceptanceMinutes: 20, isCustomPackFriendly: false },
      { ...perfectCand, sellerId: 's-best', reliabilityScore: 98, avgAcceptanceMinutes: 3, isCustomPackFriendly: true },
    ]);
    expect(ranked[0]?.candidate.sellerId).toBe('s-best');
  });
});

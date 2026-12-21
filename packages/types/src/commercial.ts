export type FeeType = 'percentage' | 'fixed';

export type FeeTarget = 'customer' | 'seller';

export type SubscriptionAudience = 'customer' | 'seller';

export type BillingInterval = 'monthly' | 'quarterly' | 'annual';

export interface PlatformFeeRule {
  id: string;
  name: string;
  target: FeeTarget;
  feeType: FeeType;
  /** INR amount when feeType='fixed', or percentage (0..100) when feeType='percentage'. */
  value: number;
  minFeeInr: number;
  maxFeeInr: number | null;
  isActive: boolean;
}

export interface SellerCommissionRule {
  id: string;
  name: string;
  categoryId: string | null;
  sellerId: string | null;
  commissionType: FeeType;
  /** INR amount when fixed, or percentage (0..100) when percentage. */
  value: number;
  isActive: boolean;
}

export interface SettlementCalculationInput {
  orderItemSubtotalInr: number;
  promotionalDiscountInr: number;
  platformSubsidyInr: number;
  commissionRule: SellerCommissionRule;
  sellerPlatformFeeRule?: PlatformFeeRule | null;
  sellerDeliveryShareInr: number;
  refundedAmountInr: number;
}

export interface SettlementCalculationResult {
  grossOrderValueInr: number;
  promotionalDiscountInr: number;
  platformSubsidyInr: number;
  commissionInr: number;
  sellerPlatformFeeInr: number;
  sellerDeliveryShareInr: number;
  refundedAmountInr: number;
  netSellerPayoutInr: number;
}

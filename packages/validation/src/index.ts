import { z } from 'zod';

export const loginSchema = z.object({
  email: z.string().trim().email('Enter a valid email address'),
  password: z.string().min(8, 'Password must be at least 8 characters'),
});
export type LoginInput = z.infer<typeof loginSchema>;

export const registerSchema = loginSchema.extend({
  fullName: z.string().trim().min(2, 'Enter your full name').max(120),
  phone: z
    .string()
    .trim()
    .regex(/^\+?[1-9]\d{9,14}$/, 'Enter a valid phone number')
    .optional(),
});
export type RegisterInput = z.infer<typeof registerSchema>;

export const fssaiNumberSchema = z
  .string()
  .trim()
  .regex(/^\d{14}$/, 'FSSAI license number must be exactly 14 digits');

export const panSchema = z
  .string()
  .trim()
  .toUpperCase()
  .regex(/^[A-Z]{5}[0-9]{4}[A-Z]$/, 'PAN must be 10 characters (e.g. ABCDE1234F)');

export function maskPan(pan: string | null | undefined): string | null {
  if (!pan) return null;
  const clean = pan.trim().toUpperCase();
  if (clean.length !== 10) return '••••••';
  return `•••••${clean.slice(5, 9)}•`;
}

export const sellerOnboardingSchema = z.object({
  businessName: z.string().trim().min(2).max(160),
  legalEntityName: z.string().trim().min(2).max(200).optional(),
  legalEntityType: z
    .enum([
      'individual',
      'sole_proprietorship',
      'partnership',
      'llp',
      'private_limited',
      'fpo_cooperative',
      'other',
    ])
    .optional(),
  email: z.string().trim().email(),
  phone: z.string().trim().regex(/^\+?[1-9]\d{9,14}$/, 'Enter a valid phone number'),
  addressLine1: z.string().trim().min(5).max(200).optional(),
  city: z.string().trim().min(2).max(100),
  state: z.string().trim().min(2).max(100),
  postalCode: z.string().trim().regex(/^\d{6}$/, 'Enter a valid 6-digit postal code'),
  pickupAddressLine1: z.string().trim().min(5).max(200).optional(),
  pickupCity: z.string().trim().min(2).max(100).optional(),
  pickupState: z.string().trim().min(2).max(100).optional(),
  pickupPostalCode: z.string().trim().regex(/^\d{6}$/, 'Enter a valid 6-digit pickup postal code').optional(),
  pan: panSchema.optional(),
  fssaiLicenseNumber: fssaiNumberSchema.optional(),
  gstin: z
    .string()
    .trim()
    .regex(/^[0-9A-Z]{15}$/, 'GSTIN must be 15 uppercase alphanumeric characters')
    .optional(),
  payoutAccountLast4: z
    .string()
    .trim()
    .regex(/^\d{4}$/, 'Enter only the last 4 digits of the bank account')
    .optional(),
  payoutIfsc: z
    .string()
    .trim()
    .toUpperCase()
    .regex(/^[A-Z]{4}0[A-Z0-9]{6}$/, 'Enter a valid 11-character IFSC code')
    .optional(),
  agreementAccepted: z.boolean().refine((v) => v === true, {
    message: 'You must accept the PLAZ Seller Agreement to submit onboarding.',
  }),
});
export type SellerOnboardingInput = z.infer<typeof sellerOnboardingSchema>;

export const productCategorySchema = z.object({
  parentId: z.string().uuid().nullable().optional(),
  name: z.string().trim().min(2).max(100),
  slug: z
    .string()
    .trim()
    .regex(/^[a-z0-9]+(?:-[a-z0-9]+)*$/, 'Slug must be lowercase kebab-case'),
  description: z.string().trim().max(500).optional(),
  requiresColdChain: z.boolean().default(false),
  requiresFssai: z.boolean().default(true),
  sortOrder: z.number().int().nonnegative().default(0),
});
export type ProductCategoryInput = z.infer<typeof productCategorySchema>;

export const productCreateSchema = z.object({
  categoryId: z.string().uuid('Select a valid category'),
  sku: z.string().trim().min(2).max(60),
  name: z.string().trim().min(2).max(160),
  slug: z.string().trim().regex(/^[a-z0-9]+(?:-[a-z0-9]+)*$/),
  shortDescription: z.string().trim().max(240).optional(),
  unitLabel: z.string().trim().min(1).max(40),
  netWeightKg: z.number().positive(),
  basePriceInr: z.number().nonnegative(),
  mrpInr: z.number().nonnegative().optional(),
  shelfLifeDays: z.number().int().positive().optional(),
  requiresColdChain: z.boolean().default(false),
  isSubscriptionEligible: z.boolean().default(false),
  isPreorderEligible: z.boolean().default(false),
  isBatchOrderEligible: z.boolean().default(false),
  originRegion: z.string().trim().max(120).optional(),
});
export type ProductCreateInput = z.infer<typeof productCreateSchema>;

export const collectionHubSchema = z.object({
  code: z.string().trim().min(2).max(30).toUpperCase(),
  name: z.string().trim().min(2).max(120),
  hubType: z.enum(['origin', 'transit', 'destination', 'hybrid']),
  addressLine1: z.string().trim().min(5).max(200),
  city: z.string().trim().min(2).max(100),
  state: z.string().trim().min(2).max(100),
  postalCode: z.string().trim().regex(/^\d{6}$/, 'Enter a valid 6-digit postal code'),
  latitude: z.number().min(-90).max(90),
  longitude: z.number().min(-180).max(180),
  hasColdStorage: z.boolean().default(false),
  capacityKg: z.number().positive(),
});
export type CollectionHubInput = z.infer<typeof collectionHubSchema>;

export const logisticsRateRuleSchema = z
  .object({
    name: z.string().trim().min(3).max(120),
    scope: z.enum(['same_city', 'same_state', 'interstate']),
    categoryId: z.string().uuid().nullable().optional(),
    baseFeeInr: z.number().nonnegative(),
    perKgRateInr: z.number().nonnegative(),
    perKmRateInr: z.number().nonnegative(),
    volumetricDivisor: z.number().positive(),
    hubHandlingFeeInr: z.number().nonnegative(),
    lastMileBaseFeeInr: z.number().nonnegative(),
    coldChainSurchargeInr: z.number().nonnegative(),
    plazSubsidyRatio: z.number().min(0).max(1),
    sellerShareRatio: z.number().min(0).max(1),
    minChargeInr: z.number().nonnegative(),
    maxChargeInr: z.number().positive().nullable().optional(),
  })
  .refine((rule) => rule.plazSubsidyRatio + rule.sellerShareRatio <= 1, {
    message: 'Combined PLAZ subsidy and seller share cannot exceed 100%',
    path: ['sellerShareRatio'],
  });
export type LogisticsRateRuleInput = z.infer<typeof logisticsRateRuleSchema>;

export const platformFeeSchema = z.object({
  name: z.string().trim().min(2).max(120),
  target: z.enum(['customer', 'seller']),
  feeType: z.enum(['percentage', 'fixed']),
  value: z.number().nonnegative(),
  minFeeInr: z.number().nonnegative().default(0),
  maxFeeInr: z.number().positive().nullable().optional(),
});
export type PlatformFeeInput = z.infer<typeof platformFeeSchema>;

export const customerAddressSchema = z.object({
  label: z.string().trim().min(1).max(40).default('Home'),
  recipientName: z.string().trim().min(2).max(120),
  recipientPhone: z.string().trim().regex(/^\+?[1-9]\d{9,14}$/, 'Enter a valid phone number'),
  addressLine1: z.string().trim().min(5).max(200),
  addressLine2: z.string().trim().max(200).optional(),
  landmark: z.string().trim().max(120).optional(),
  city: z.string().trim().min(2).max(100),
  state: z.string().trim().min(2).max(100),
  postalCode: z.string().trim().regex(/^\d{6}$/, 'Enter a valid 6-digit postal code'),
});
export type CustomerAddressInput = z.infer<typeof customerAddressSchema>;

export const complaintSchema = z.object({
  orderId: z.string().uuid().optional(),
  category: z.enum(['quality', 'delivery', 'payment', 'refund', 'compliance']),
  priority: z.enum(['low', 'normal', 'high', 'urgent']).default('normal'),
  subject: z.string().trim().min(4).max(160),
  description: z.string().trim().min(10).max(2000),
});
export type ComplaintInput = z.infer<typeof complaintSchema>;

export const reviewSchema = z.object({
  productId: z.string().uuid(),
  sellerId: z.string().uuid(),
  rating: z.number().int().min(1).max(5),
  title: z.string().trim().max(120).optional(),
  comment: z.string().trim().max(1500).optional(),
});
export type ReviewInput = z.infer<typeof reviewSchema>;

export const otpCodeSchema = z
  .string()
  .trim()
  .regex(/^\d{4,6}$/, 'OTP must be 4 to 6 digits');

export const custodyScanSchema = z.object({
  trackingNumber: z.string().trim().min(4, 'Enter a valid tracking number').max(64),
  stage: z.enum([
    'pickup',
    'origin_hub_received',
    'sorted_dispatched',
    'dest_hub_received',
    'out_for_delivery',
  ]),
});
export type CustodyScanInput = z.infer<typeof custodyScanSchema>;

export const offerReservationSchema = z.object({
  offerId: z.string().uuid(),
  variantId: z.string().uuid(),
  unitsRequested: z.number().int().positive(),
  idempotencyKey: z.string().trim().min(8, 'Idempotency key must be at least 8 characters').max(128),
  ttlMinutes: z.number().int().min(1).max(30).default(15),
});
export type OfferReservationInput = z.infer<typeof offerReservationSchema>;

export * from './media';

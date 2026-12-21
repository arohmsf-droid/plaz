export type ProductTagTier = 'base' | 'gold' | 'organic';

export type SellerLifecycleStatus =
  | 'draft'
  | 'submitted'
  | 'under_review'
  | 'more_info_required'
  | 'approved'
  | 'restricted'
  | 'suspended'
  | 'rejected'
  | 'closed';

export type ProductLifecycleStatus =
  | 'draft'
  | 'submitted'
  | 'under_review'
  | 'published'
  | 'paused'
  | 'rejected'
  | 'delisted'
  | 'archived';

export type OfferStatus =
  | 'draft'
  | 'scheduled'
  | 'open'
  | 'sold_out'
  | 'closed_deadline'
  | 'confirmed_for_prep'
  | 'in_preparation'
  | 'ready_for_handover'
  | 'fulfilment_in_progress'
  | 'completed'
  | 'cancelled'
  | 'suspended';

export type AcceptanceStatus =
  | 'pending'
  | 'accepted'
  | 'partially_accepted'
  | 'rejected'
  | 'overdue'
  | 'recovery_in_progress'
  | 'replacement_offered'
  | 'replaced'
  | 'cancelled_refunded';

export type PackMode = 'standard_only' | 'multi_predefined' | 'custom_within_limits';

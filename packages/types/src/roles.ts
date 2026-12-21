/**
 * PLAZ Platform Role-Based Access Control (RBAC) roles.
 * Stored in public.user_roles — never trust client-supplied role claims alone.
 */
export const PLAZ_ROLES = [
  'super_admin',
  'admin',
  'ops_manager',
  'hub_manager',
  'quality_inspector',
  'verification_reviewer',
  'finance_manager',
  'support_agent',
  'seller',
  'customer',
  'delivery_partner',
] as const;

export type PlazRole = (typeof PLAZ_ROLES)[number];

/** Roles permitted to access the PLAZ Admin Portal. */
export const ADMIN_PORTAL_ROLES: readonly PlazRole[] = [
  'super_admin',
  'admin',
  'ops_manager',
  'hub_manager',
  'quality_inspector',
  'verification_reviewer',
  'finance_manager',
  'support_agent',
] as const;

export function isAdminPortalRole(role: PlazRole): boolean {
  return ADMIN_PORTAL_ROLES.includes(role);
}

export interface UserProfile {
  id: string;
  email: string;
  phone: string | null;
  fullName: string;
  avatarUrl: string | null;
  isActive: boolean;
  createdAt: string;
  updatedAt: string;
}

export interface UserRoleAssignment {
  id: string;
  userId: string;
  role: PlazRole;
  assignedBy: string | null;
  createdAt: string;
}

-- =============================================================================
-- PLAZ Migration 00008: Triggers, Audit Protection & Auth Sync
-- =============================================================================

CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at = NOW();
  RETURN NEW;
END;
$$;

-- Apply updated_at triggers across mutable tables
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'users', 'customers', 'customer_addresses', 'sellers', 'seller_documents',
    'seller_verifications', 'product_categories', 'products', 'inventory',
    'product_batches', 'quality_inspections', 'lab_reports', 'verification_badges',
    'carts', 'cart_items', 'subscription_plans', 'subscriptions', 'orders',
    'order_items', 'reviews', 'complaints', 'collection_hubs', 'hub_inventory',
    'delivery_partners', 'logistics_rate_rules', 'logistics_shipments',
    'delivery_assignments', 'platform_fees', 'seller_commissions', 'payments',
    'refunds', 'seller_settlements'
  ]
  LOOP
    EXECUTE format(
      'CREATE TRIGGER trg_%I_updated_at BEFORE UPDATE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

-- Automatically sync new Supabase Auth user to public.users
CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.users (id, email, full_name, phone)
  VALUES (
    NEW.id,
    NEW.email,
    COALESCE(NEW.raw_user_meta_data->>'full_name', ''),
    NEW.phone
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

CREATE TRIGGER on_auth_user_created
  AFTER INSERT ON auth.users
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_new_auth_user();

-- Prevent tampering with immutable audit logs and financial ledger entries
CREATE OR REPLACE FUNCTION public.prevent_immutable_mutation()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  RAISE EXCEPTION 'Records in % are immutable and cannot be updated or deleted.', TG_TABLE_NAME;
END;
$$;

CREATE TRIGGER trg_audit_logs_immutable
  BEFORE UPDATE OR DELETE ON public.audit_logs
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_immutable_mutation();

CREATE TRIGGER trg_financial_ledger_immutable
  BEFORE UPDATE OR DELETE ON public.financial_ledger_entries
  FOR EACH ROW
  EXECUTE FUNCTION public.prevent_immutable_mutation();

-- Generic audit logger for sensitive administrative tables
CREATE OR REPLACE FUNCTION public.log_admin_audit()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  INSERT INTO public.audit_logs (actor_user_id, action, entity_table, entity_id, before_state, after_state)
  VALUES (
    auth.uid(),
    TG_OP,
    TG_TABLE_NAME,
    COALESCE(NEW.id::TEXT, OLD.id::TEXT),
    CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN to_jsonb(OLD) ELSE NULL END,
    CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN to_jsonb(NEW) ELSE NULL END
  );
  RETURN COALESCE(NEW, OLD);
END;
$$;

DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'user_roles', 'sellers', 'seller_verifications', 'awarded_verification_badges',
    'logistics_rate_rules', 'platform_fees', 'seller_commissions', 'seller_settlements',
    'refunds'
  ]
  LOOP
    EXECUTE format(
      'CREATE TRIGGER trg_%I_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.log_admin_audit();',
      tbl, tbl
    );
  END LOOP;
END;
$$;

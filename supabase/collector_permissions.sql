-- FawziNet Accounting: collector login and permissions
-- Apply in Supabase SQL Editor before creating collector login accounts.

ALTER TABLE public.collectors
  ADD COLUMN IF NOT EXISTS auth_user_id uuid UNIQUE,
  ADD COLUMN IF NOT EXISTS login_email text UNIQUE,
  ADD COLUMN IF NOT EXISTS permissions jsonb NOT NULL DEFAULT '{
    "view_only_due_invoices": false,
    "view_dashboard_values": false,
    "can_create_invoice": false,
    "allow_partial_collect": false,
    "can_create_invoice_with_auto_renew": false,
    "can_view_transactions_mobile": false,
    "is_super_collector": false
  }'::jsonb;

ALTER TABLE public.collectors
  DROP CONSTRAINT IF EXISTS collectors_permissions_object_check;
ALTER TABLE public.collectors
  ADD CONSTRAINT collectors_permissions_object_check
  CHECK (jsonb_typeof(permissions) = 'object');

CREATE OR REPLACE FUNCTION public.is_fawzinet_admin()
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT auth.uid() IS NOT NULL
     AND auth.uid() IN (
       'f4de7792-3589-4882-a033-3791fd4d7a9d'::uuid,
       '56fd8685-73dc-434a-84ac-8897467f558c'::uuid,
       '741cff89-66fa-45b7-83a2-b37ada8b38ee'::uuid
     )
     AND NOT EXISTS (
       SELECT 1 FROM public.collectors c WHERE c.auth_user_id = auth.uid()
     );
$$;

ALTER TABLE public.collectors ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS fawzinet_admin_only ON public.collectors;
DROP POLICY IF EXISTS fawzinet_admin_all_collectors ON public.collectors;
DROP POLICY IF EXISTS collector_read_self ON public.collectors;

CREATE POLICY fawzinet_admin_all_collectors ON public.collectors
  FOR ALL TO authenticated
  USING (public.is_fawzinet_admin())
  WITH CHECK (public.is_fawzinet_admin());

CREATE POLICY collector_read_self ON public.collectors
  FOR SELECT TO authenticated
  USING (auth_user_id = auth.uid() AND is_active = true);

COMMENT ON COLUMN public.collectors.permissions IS
'Per-collector permissions controlled from the FawziNet Accounting browser admin.';

-- Collector accounts, strict access control, payment attribution, and wallet ledger.
-- Run this migration in Supabase SQL Editor before enabling collector logins.

-- Make this script self-contained: create the collector table and assignment
-- column if the earlier collectors.sql setup has not been applied yet.
CREATE TABLE IF NOT EXISTS public.collectors (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name text NOT NULL,
  phone text,
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.customers
  ADD COLUMN IF NOT EXISTS collector_id uuid
  REFERENCES public.collectors(id) ON DELETE SET NULL;

ALTER TABLE public.collectors ENABLE ROW LEVEL SECURITY;

ALTER TABLE public.collectors
  ADD COLUMN IF NOT EXISTS auth_user_id uuid UNIQUE,
  ADD COLUMN IF NOT EXISTS login_email text UNIQUE;

ALTER TABLE public.payments
  ADD COLUMN IF NOT EXISTS collector_id uuid REFERENCES public.collectors(id) ON DELETE SET NULL;

CREATE TABLE IF NOT EXISTS public.collector_wallet_transactions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  collector_id uuid NOT NULL REFERENCES public.collectors(id) ON DELETE RESTRICT,
  transaction_type text NOT NULL CHECK (transaction_type IN ('collection', 'settlement', 'adjustment')),
  amount numeric(12,2) NOT NULL CHECK (amount <> 0),
  payment_id uuid REFERENCES public.payments(id) ON DELETE SET NULL,
  notes text,
  created_by uuid REFERENCES auth.users(id) ON DELETE SET NULL DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.collector_wallet_transactions ENABLE ROW LEVEL SECURITY;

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

CREATE OR REPLACE FUNCTION public.current_fawzinet_collector_id()
RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT c.id FROM public.collectors c WHERE c.auth_user_id = auth.uid() AND c.is_active = true LIMIT 1;
$$;


CREATE OR REPLACE FUNCTION public.collector_can_view_customer(p_customer_id uuid)
RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.customers c
    WHERE c.id = p_customer_id
      AND c.collector_id = public.current_fawzinet_collector_id()
      AND EXISTS (
        SELECT 1 FROM public.invoices i
        WHERE i.customer_id = c.id AND COALESCE(i.amount_paid,0) < COALESCE(i.total,0)
      )
  );
$$;

-- Rebuild policies on sensitive tables from a clean slate. PostgreSQL combines
-- permissive policies with OR, so leaving an old broad policy could bypass isolation.
DO $$
DECLARE p record;
BEGIN
  FOR p IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = ANY (ARRAY[
        'customers','customer_services','services','collectors','invoices',
        'payments','receipts','invoice_items','expenses',
        'collector_wallet_transactions','whatsapp_broadcast_logs'
      ])
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I',
      p.policyname, p.schemaname, p.tablename);
  END LOOP;
END $$;

-- Preserve the existing WhatsApp log access rules after the policy reset above.
CREATE POLICY whatsapp_broadcast_logs_insert_own ON public.whatsapp_broadcast_logs
  FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id);
CREATE POLICY whatsapp_broadcast_logs_select_own ON public.whatsapp_broadcast_logs
  FOR SELECT TO authenticated USING (auth.uid() = user_id);

DROP POLICY IF EXISTS fawzinet_admin_all_customers ON public.customers;
CREATE POLICY fawzinet_admin_all_customers ON public.customers
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS collector_read_assigned_customers ON public.customers;
CREATE POLICY collector_read_assigned_customers ON public.customers
  FOR SELECT TO authenticated USING (public.collector_can_view_customer(id));


CREATE OR REPLACE FUNCTION public.prevent_delete_linked_collector()
RETURNS trigger
LANGUAGE plpgsql
AS $function$
BEGIN
  IF OLD.auth_user_id IS NOT NULL THEN
    RAISE EXCEPTION 'Cannot delete a collector with a login account; deactivate the account instead.';
  END IF;
  RETURN OLD;
END;
$function$;
DROP TRIGGER IF EXISTS protect_linked_collector_delete ON public.collectors;
CREATE TRIGGER protect_linked_collector_delete
BEFORE DELETE ON public.collectors
FOR EACH ROW EXECUTE FUNCTION public.prevent_delete_linked_collector();

DROP POLICY IF EXISTS fawzinet_admin_all_collectors ON public.collectors;
CREATE POLICY fawzinet_admin_all_collectors ON public.collectors
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS collector_read_self ON public.collectors;
CREATE POLICY collector_read_self ON public.collectors
  FOR SELECT TO authenticated USING (auth_user_id = auth.uid());

DROP POLICY IF EXISTS fawzinet_admin_all_customer_services ON public.customer_services;
CREATE POLICY fawzinet_admin_all_customer_services ON public.customer_services
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS fawzinet_admin_all_services ON public.services;
CREATE POLICY fawzinet_admin_all_services ON public.services
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS fawzinet_admin_all_invoices ON public.invoices;
CREATE POLICY fawzinet_admin_all_invoices ON public.invoices
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS collector_read_assigned_due_invoices ON public.invoices;
CREATE POLICY collector_read_assigned_due_invoices ON public.invoices
  FOR SELECT TO authenticated USING (
    amount_paid < total AND EXISTS (
      SELECT 1 FROM public.customers c
      WHERE c.id = invoices.customer_id
        AND c.collector_id = public.current_fawzinet_collector_id()
    )
  );

DROP POLICY IF EXISTS fawzinet_admin_all_payments ON public.payments;
CREATE POLICY fawzinet_admin_all_payments ON public.payments
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS collector_read_own_payments ON public.payments;
CREATE POLICY collector_read_own_payments ON public.payments
  FOR SELECT TO authenticated USING (collector_id = public.current_fawzinet_collector_id());

DROP POLICY IF EXISTS fawzinet_admin_all_wallet_transactions ON public.collector_wallet_transactions;
CREATE POLICY fawzinet_admin_all_wallet_transactions ON public.collector_wallet_transactions
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS collector_read_own_wallet ON public.collector_wallet_transactions;
CREATE POLICY collector_read_own_wallet ON public.collector_wallet_transactions
  FOR SELECT TO authenticated USING (collector_id = public.current_fawzinet_collector_id());

-- Financial/admin tables are never visible to collector accounts.
DROP POLICY IF EXISTS fawzinet_admin_all_receipts ON public.receipts;
CREATE POLICY fawzinet_admin_all_receipts ON public.receipts
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS fawzinet_admin_all_invoice_items ON public.invoice_items;
CREATE POLICY fawzinet_admin_all_invoice_items ON public.invoice_items
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());
DROP POLICY IF EXISTS fawzinet_admin_all_expenses ON public.expenses;
CREATE POLICY fawzinet_admin_all_expenses ON public.expenses
  FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin());

CREATE OR REPLACE FUNCTION public.collector_record_payment(
  p_invoice_id uuid,
  p_amount numeric,
  p_method text DEFAULT 'قبض بالمكتب',
  p_notes text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_collector_id uuid;
  v_invoice public.invoices%ROWTYPE;
  v_payment public.payments%ROWTYPE;
  v_paid numeric(12,2);
  v_remaining numeric(12,2);
BEGIN
  v_collector_id := public.current_fawzinet_collector_id();
  IF v_collector_id IS NULL THEN RAISE EXCEPTION 'هذا الإجراء مخصص لحساب الجابي فقط.'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'المبلغ المقبوض يجب أن يكون أكبر من صفر.'; END IF;

  SELECT i.* INTO v_invoice
  FROM public.invoices i
  JOIN public.customers c ON c.id = i.customer_id
  WHERE i.id = p_invoice_id AND c.collector_id = v_collector_id
  FOR UPDATE OF i;

  IF NOT FOUND THEN RAISE EXCEPTION 'الفاتورة غير موجودة ضمن قائمة هذا الجابي.'; END IF;
  v_remaining := GREATEST(0, COALESCE(v_invoice.total,0) - COALESCE(v_invoice.amount_paid,0));
  IF p_amount > v_remaining THEN RAISE EXCEPTION 'المبلغ أكبر من الرصيد المتبقي.'; END IF;

  INSERT INTO public.payments(invoice_id, amount, receipt_number, payment_date, method, notes, collector_id)
  VALUES (p_invoice_id, p_amount, 'REC-' || right(replace(gen_random_uuid()::text,'-',''),8), now(), COALESCE(NULLIF(p_method,''),'قبض بالمكتب'), p_notes, v_collector_id)
  RETURNING * INTO v_payment;

  -- The existing payment_update_invoice trigger recalculates amount_paid and status
  -- from payments. Do not update invoices here, or the invoice total may be counted twice.
  v_paid := COALESCE(v_invoice.amount_paid,0) + p_amount;

  INSERT INTO public.collector_wallet_transactions(collector_id, transaction_type, amount, payment_id, notes)
  VALUES (v_collector_id, 'collection', p_amount, v_payment.id, 'تحصيل من المشترك');

  RETURN jsonb_build_object('payment_id',v_payment.id,'receipt_number',v_payment.receipt_number,
    'amount',p_amount,'remaining',GREATEST(0,COALESCE(v_invoice.total,0)-v_paid));
END;
$$;

CREATE OR REPLACE FUNCTION public.collector_wallet_balance(p_collector_id uuid)
RETURNS numeric
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = public
AS $$
  SELECT COALESCE(SUM(amount),0)
  FROM public.collector_wallet_transactions
  WHERE collector_id = p_collector_id
    AND (public.is_fawzinet_admin() OR p_collector_id = public.current_fawzinet_collector_id());
$$;

CREATE OR REPLACE FUNCTION public.admin_settle_collector(p_collector_id uuid, p_amount numeric, p_notes text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE v_balance numeric(12,2);
BEGIN
  IF NOT public.is_fawzinet_admin() THEN RAISE EXCEPTION 'غير مسموح.'; END IF;
  IF p_amount IS NULL OR p_amount <= 0 THEN RAISE EXCEPTION 'أدخل مبلغاً صحيحاً.'; END IF;
  PERFORM 1 FROM public.collectors WHERE id=p_collector_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'الجابي غير موجود.'; END IF;
  SELECT COALESCE(SUM(amount),0) INTO v_balance FROM public.collector_wallet_transactions WHERE collector_id=p_collector_id;
  IF p_amount > v_balance THEN RAISE EXCEPTION 'المبلغ أكبر من رصيد محفظة الجابي.'; END IF;
  INSERT INTO public.collector_wallet_transactions(collector_id,transaction_type,amount,notes)
  VALUES(p_collector_id,'settlement',-p_amount,COALESCE(p_notes,'تسليم المبلغ للإدارة'));
  RETURN jsonb_build_object('collector_id',p_collector_id,'settled',p_amount,'balance',v_balance-p_amount);
END;
$$;

REVOKE ALL ON FUNCTION public.collector_record_payment(uuid,numeric,text,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.collector_record_payment(uuid,numeric,text,text) TO authenticated;
REVOKE ALL ON FUNCTION public.collector_wallet_balance(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.collector_wallet_balance(uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_settle_collector(uuid,numeric,text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION public.admin_settle_collector(uuid,numeric,text) TO authenticated;

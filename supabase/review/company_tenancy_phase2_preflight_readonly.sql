-- READ-ONLY PREFLIGHT — Phase 2 ISP company bootstrap review.
-- Safe to run against the live project: SELECT statements only.
-- This script deliberately does not create companies, memberships, or change rows.
-- Review the output before authoring any backfill or composite constraints.

-- 1) Verify the current fixed FawziNet admin identity without returning email/PII.
select exists (
  select 1 from auth.users
  where id = 'f4de7792-3589-4882-a033-3791fd4d7a9d'::uuid
    and lower(email) = 'fkawekji@gmail.com'
    and email_confirmed_at is not null
) as fixed_admin_identity_exists_and_confirmed;

-- 2) Baseline row counts and collector-account mapping readiness.
select
  (select count(*) from auth.users) as auth_user_count,
  (select count(*) from collectors) as collector_count,
  (select count(*) from collectors where auth_user_id is not null) as collectors_with_auth_user,
  (select count(*) from collectors where is_active) as active_collectors,
  (select count(*) from collectors c left join auth.users u on u.id = c.auth_user_id
    where c.auth_user_id is not null and u.id is null) as orphan_collector_auth_links,
  (select count(*) from customers) as customer_count,
  (select count(*) from invoices) as invoice_count,
  (select count(*) from payments) as payment_count,
  (select count(*) from receipts) as receipt_count;

-- 3) Verify collector-to-Auth email mapping readiness without exposing email addresses.
-- Exact normalized email match is evidence for review, not automatic permission to link.
select
  count(*) as collector_rows,
  count(*) filter (where c.auth_user_id is not null) as already_linked,
  count(*) filter (where nullif(trim(c.login_email), '') is not null) as collectors_with_login_email,
  count(*) filter (where u.id is not null) as exact_auth_email_matches,
  count(distinct u.id) filter (where u.id is not null) as distinct_matched_auth_users,
  count(*) filter (where u.id is not null and u.email_confirmed_at is not null) as confirmed_exact_matches
from public.collectors c
left join auth.users u on lower(trim(u.email)) = lower(trim(c.login_email));

-- 4) Confirm existing relationship constraints before composite-FK design.
select
  conrelid::regclass as child_table,
  conname,
  pg_get_constraintdef(oid) as relationship
from pg_constraint
where contype = 'f'
  and connamespace = 'public'::regnamespace
order by conrelid::regclass::text, conname;

-- 5) Detect orphan references (expected zero while current FKs are valid).
select 'customer_services.customer_id' as relation, count(*) as orphan_rows
from customer_services cs left join customers c on c.id = cs.customer_id where c.id is null
union all
select 'customer_services.service_id', count(*)
from customer_services cs left join services s on s.id = cs.service_id where cs.service_id is not null and s.id is null
union all
select 'customers.collector_id', count(*)
from customers c left join collectors co on co.id = c.collector_id where c.collector_id is not null and co.id is null
union all
select 'invoices.customer_id', count(*)
from invoices i left join customers c on c.id = i.customer_id where c.id is null
union all
select 'invoice_items.invoice_id', count(*)
from invoice_items ii left join invoices i on i.id = ii.invoice_id where i.id is null
union all
select 'payments.invoice_id', count(*)
from payments p left join invoices i on i.id = p.invoice_id where i.id is null
union all
select 'payments.collector_id', count(*)
from payments p left join collectors c on c.id = p.collector_id where p.collector_id is not null and c.id is null
union all
select 'receipts.invoice_id', count(*)
from receipts r left join invoices i on i.id = r.invoice_id where r.invoice_id is not null and i.id is null
union all
select 'receipts.customer_id', count(*)
from receipts r left join customers c on c.id = r.customer_id where r.customer_id is not null and c.id is null
union all
select 'collector_wallet_transactions.collector_id', count(*)
from collector_wallet_transactions w left join collectors c on c.id = w.collector_id where c.id is null
union all
select 'collector_wallet_transactions.payment_id', count(*)
from collector_wallet_transactions w left join payments p on p.id = w.payment_id where w.payment_id is not null and p.id is null
union all
select 'whatsapp_broadcast_logs.customer_id', count(*)
from whatsapp_broadcast_logs w left join customers c on c.id = w.customer_id where w.customer_id is not null and c.id is null;

-- 6) Inspect current generated-column metadata; do not insert invoices.total.
select
  column_name,
  is_generated,
  generation_expression,
  is_nullable
from information_schema.columns
where table_schema = 'public'
  and table_name = 'invoices'
  and column_name in ('subtotal','discount_amount','fee','total','amount_paid')
order by ordinal_position;

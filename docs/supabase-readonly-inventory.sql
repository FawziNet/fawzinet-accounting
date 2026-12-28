-- ISPInvoices / FawziNet — complete Supabase inventory (READ ONLY)
-- Run in Supabase SQL Editor. Every statement below is SELECT-only.
-- No CREATE / ALTER / INSERT / UPDATE / DELETE / GRANT / REVOKE / TRUNCATE.
-- Export the result sets without secrets. Do not export Auth password hashes or API keys.
--
-- Run each section separately if the SQL Editor only shows the final result set.

-- A. Schemas and relations: tables, views, materialized views, partitions, foreign tables.
SELECT n.nspname AS schema_name, c.relname AS object_name,
       CASE c.relkind WHEN 'r' THEN 'table' WHEN 'p' THEN 'partitioned_table'
         WHEN 'v' THEN 'view' WHEN 'm' THEN 'materialized_view'
         WHEN 'f' THEN 'foreign_table' ELSE c.relkind::text END AS object_type,
       c.reltuples::bigint AS estimated_rows,
       c.relrowsecurity AS rls_enabled, c.relforcerowsecurity AS rls_forced
FROM pg_class c JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
  AND n.nspname NOT LIKE 'pg_toast%' AND c.relkind IN ('r','p','v','m','f')
ORDER BY 1,2;

-- B. Columns, types, defaults, nullability, generated/identity status.
SELECT table_schema, table_name, ordinal_position, column_name, data_type,
       udt_schema, udt_name, is_nullable, column_default, is_identity,
       identity_generation, is_generated, generation_expression
FROM information_schema.columns
WHERE table_schema NOT IN ('pg_catalog','information_schema')
ORDER BY table_schema,table_name,ordinal_position;

-- C. Primary keys, foreign keys, unique/check/exclusion constraints.
SELECT n.nspname AS schema_name, t.relname AS table_name, con.conname AS constraint_name,
       CASE con.contype WHEN 'p' THEN 'PRIMARY KEY' WHEN 'f' THEN 'FOREIGN KEY'
         WHEN 'u' THEN 'UNIQUE' WHEN 'c' THEN 'CHECK' WHEN 'x' THEN 'EXCLUSION'
         ELSE con.contype::text END AS constraint_type,
       pg_get_constraintdef(con.oid,true) AS definition,
       con.convalidated AS is_validated
FROM pg_constraint con
JOIN pg_class t ON t.oid=con.conrelid
JOIN pg_namespace n ON n.oid=t.relnamespace
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY 1,2,3;

-- D. Indexes, including partial/unique indexes.
SELECT schemaname, tablename, indexname, indexdef
FROM pg_indexes
WHERE schemaname NOT IN ('pg_catalog','information_schema')
ORDER BY schemaname,tablename,indexname;

-- E. RLS status and every policy (including permissive/restrictive mode).
SELECT schemaname, tablename, policyname, permissive, roles, cmd,
       qual AS using_expression, with_check
FROM pg_policies
ORDER BY schemaname,tablename,policyname;

-- F. Table, sequence, and schema privileges. Review broad grants carefully.
SELECT grantee, table_schema, table_name, privilege_type, is_grantable
FROM information_schema.role_table_grants
WHERE table_schema NOT IN ('pg_catalog','information_schema')
ORDER BY table_schema,table_name,grantee,privilege_type;

-- Routine grants use routine_schema/routine_name in information_schema.
SELECT grantee, routine_schema, routine_name, privilege_type, is_grantable
FROM information_schema.role_routine_grants
WHERE routine_schema NOT IN ('pg_catalog','information_schema')
ORDER BY routine_schema,routine_name,grantee,privilege_type;

-- G. Triggers and their target functions.
SELECT trigger_schema, event_object_schema, event_object_table, trigger_name,
       event_manipulation, action_timing, action_orientation,
       action_statement
FROM information_schema.triggers
WHERE trigger_schema NOT IN ('pg_catalog','information_schema')
ORDER BY event_object_schema,event_object_table,trigger_name,event_manipulation;

-- H. User-defined functions/procedures: metadata only; does not expose function source.
SELECT n.nspname AS routine_schema, p.proname AS routine_name,
       pg_get_function_identity_arguments(p.oid) AS identity_arguments,
       pg_get_function_result(p.oid) AS result_type,
       p.prokind AS routine_kind, p.prosecdef AS security_definer,
       p.provolatile AS volatility, p.proconfig AS function_settings,
       r.rolname AS owner
FROM pg_proc p
JOIN pg_namespace n ON n.oid=p.pronamespace
JOIN pg_roles r ON r.oid=p.proowner
WHERE n.nspname NOT IN ('pg_catalog','information_schema')
ORDER BY 1,2,3;

-- I. Auth/storage/extension inventory (metadata only).
SELECT extname, extversion, n.nspname AS extension_schema
FROM pg_extension e JOIN pg_namespace n ON n.oid=e.extnamespace
ORDER BY extname;

SELECT schemaname, tablename, policyname, permissive, roles, cmd,
       qual AS using_expression, with_check
FROM pg_policies
WHERE schemaname='storage'
ORDER BY tablename,policyname;

-- Storage buckets only; no object names or file contents.
SELECT id, name, public, file_size_limit, allowed_mime_types, created_at, updated_at
FROM storage.buckets
ORDER BY name;

-- J. Auth trigger metadata (not user records).
SELECT trigger_schema,event_object_schema,event_object_table,trigger_name,
       event_manipulation,action_timing,action_statement
FROM information_schema.triggers
WHERE event_object_schema='auth'
ORDER BY event_object_table,trigger_name;

-- K. Optional receipts/payment reconciliation summary.
-- These queries assume the existing public tables are present.
SELECT 'payments' AS source, count(*) AS row_count,
       coalesce(sum(amount),0) AS total_amount,
       min(payment_date) AS first_date, max(payment_date) AS last_date
FROM public.payments
UNION ALL
SELECT 'receipts', count(*), coalesce(sum(amount),0),
       min(receipt_date), max(receipt_date)
FROM public.receipts;

SELECT
  count(*) FILTER (WHERE r.invoice_id IS NULL) AS receipts_without_invoice_id,
  count(*) FILTER (WHERE i.id IS NULL) AS receipts_with_missing_invoice,
  count(*) FILTER (WHERE c.id IS NULL) AS receipts_with_missing_customer,
  count(*) AS total_receipts
FROM public.receipts r
LEFT JOIN public.invoices i ON i.id=r.invoice_id
LEFT JOIN public.customers c ON c.id=r.customer_id;

-- L. Scheduled jobs: if pg_cron is installed, inspect it separately using:
-- SELECT * FROM cron.job ORDER BY jobid;
-- Do not run that optional query unless the pg_cron extension/schema exists.

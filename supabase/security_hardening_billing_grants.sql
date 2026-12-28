-- Proposed FawziNet API-role privilege hardening.
-- REVIEW ONLY: do not run against production until the owner approves a maintenance window.
-- Read-only live catalog inspection (2026-12-28) confirmed that anon,
-- authenticated, and service_role currently hold TRUNCATE and TRIGGER on
-- multiple public business tables. RLS does not protect TRUNCATE.
--
-- This script removes only TRUNCATE and TRIGGER from API roles.
-- It intentionally preserves SELECT / INSERT / UPDATE / DELETE grants and
-- does not alter RLS policies, data, payment rows, or existing row triggers.
-- Existing triggers continue to fire; the TRIGGER table privilege governs
-- permission to create triggers, not normal execution of existing triggers.
--
-- Verify server-side maintenance tooling before applying, especially any
-- workflow that uses service_role to create triggers or truncate tables.

BEGIN;

REVOKE TRUNCATE, TRIGGER
ON TABLE
  public.customers,
  public.collectors,
  public.services,
  public.customer_services,
  public.invoices,
  public.invoice_items,
  public.payments,
  public.receipts,
  public.expenses,
  public.collector_wallet_transactions,
  public.whatsapp_broadcast_logs
FROM anon, authenticated, service_role;

COMMIT;

-- Post-apply verification (must return false for every row/column):
-- SELECT
--   t AS table_name,
--   has_table_privilege('anon', 'public.' || t, 'TRUNCATE') AS anon_truncate,
--   has_table_privilege('authenticated', 'public.' || t, 'TRUNCATE') AS authenticated_truncate,
--   has_table_privilege('service_role', 'public.' || t, 'TRUNCATE') AS service_role_truncate,
--   has_table_privilege('anon', 'public.' || t, 'TRIGGER') AS anon_trigger,
--   has_table_privilege('authenticated', 'public.' || t, 'TRIGGER') AS authenticated_trigger,
--   has_table_privilege('service_role', 'public.' || t, 'TRIGGER') AS service_role_trigger
-- FROM unnest(ARRAY[
--   'customers','collectors','services','customer_services','invoices',
--   'invoice_items','payments','receipts','expenses',
--   'collector_wallet_transactions','whatsapp_broadcast_logs'
-- ]) AS t
-- ORDER BY t;

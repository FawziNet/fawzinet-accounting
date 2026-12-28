-- FawziNet billing table privilege hardening
-- Review on the feature branch before applying manually to Supabase.
-- This migration does not change rows, payment records, RLS policies, or triggers.
-- It revokes these privileges from API roles AND service_role. Before relying on
-- server-side maintenance/migration workflows, verify none explicitly require them.
BEGIN;

REVOKE TRUNCATE, TRIGGER
ON TABLE public.invoices, public.payments
FROM anon, authenticated, service_role;

COMMIT;

-- Expected verification: anon/authenticated/service_role should have no
-- TRUNCATE or TRIGGER privilege on either table.
-- Keep the existing SELECT/INSERT/UPDATE/DELETE grants unchanged here:
-- their effective access remains governed by the existing RLS policies.

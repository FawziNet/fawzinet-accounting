-- Isolated hardening for the collector-delete guard trigger.
-- REVIEW ONLY: do not apply to production until tested in a development project.
-- Live definition reviewed 2026-12-28:
--   checks OLD.auth_user_id and raises; it references no tables or helper routines.
-- Empty search_path is safe because the body uses only PL/pgSQL constructs,
-- OLD row fields, and RAISE. No behavior or grants are changed.

BEGIN;
ALTER FUNCTION public.prevent_delete_linked_collector()
  SET search_path = '';
COMMIT;

-- Verify:
-- SELECT p.oid::regprocedure, p.proconfig
-- FROM pg_proc p
-- WHERE p.oid = 'public.prevent_delete_linked_collector()'::regprocedure;
--
-- Regression test in a disposable development database:
-- 1. Deleting a collector with auth_user_id IS NOT NULL must raise the existing message.
-- 2. Deleting an unlinked collector must continue to follow existing FK/trigger behavior.
-- 3. Ordinary collector update/deactivation and linked payment history must remain unchanged.

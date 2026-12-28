# Live Supabase read-only security inventory — 2026-12-28

**Project:** `fawzinet-accounting` (`rkwkbxkqxmzycqprunqd`), PostgreSQL 17.12  
**Source:** live Supabase metadata, read-only SQL, Supabase Edge Function inspection, and Supabase Security Advisor.  
**Safety:** No database writes, Auth changes, Edge Function deployments, branch merges, or production deployments were performed.

## 1. Live database inventory

- 11 public base tables were found: `collector_wallet_transactions`, `collectors`, `customer_services`, `customers`, `expenses`, `invoice_items`, `invoices`, `payments`, `receipts`, `services`, and `whatsapp_broadcast_logs`.
- RLS is enabled on all 11 tables.
- `FORCE ROW LEVEL SECURITY` is disabled on all 11 tables.
- 17 public RLS policies were confirmed in the latest catalog re-check (the earlier count of 18 in this document was stale). They are currently single-tenant FawziNet policies; they do not implement company membership or company_id isolation.
- No Storage buckets were returned by the live bucket inventory.
- No Auth hook relation was found in the Auth schema; auth trigger metadata still needs to be checked independently.
- Supabase reports one migration: `20261228130123_restrict_fawzinet_admin_to_owner_and_lock_definer_functions`.
- Supabase development branches list is empty.

RLS being enabled is not equivalent to multi-tenant isolation. The existing policies use the FawziNet administrator predicate or FawziNet collector ownership and must be replaced/extended only as part of a reviewed tenant migration.

## 2. Live public functions and triggers

The public application functions include:
- `admin_settle_collector(uuid,numeric,text)` — SECURITY DEFINER.
- `collector_can_view_customer(uuid)` — SECURITY DEFINER.
- `collector_record_payment(uuid,numeric,text,text)` — SECURITY DEFINER.
- `collector_wallet_balance(uuid)` — SECURITY DEFINER.
- `current_fawzinet_collector_id()` — SECURITY DEFINER.
- `is_fawzinet_admin()` — SECURITY DEFINER.
- `prevent_delete_linked_collector()`, `set_updated_at()`, and `update_invoice_payment()` — SECURITY INVOKER.

The live triggers protect linked collector deletion, update customer/invoice timestamps, and recalculate invoice payment totals after payment insert/update/delete.

The live `is_fawzinet_admin()` predicate currently checks a fixed Auth UUID, the owner email and confirmed-email state, and that the user is not linked to a collector. This is a single-owner FawziNet rule, not a reusable ISP company-admin model.

## 3. Security Advisor findings observed

The live Security Advisor returned:
1. **6 SECURITY DEFINER functions executable by authenticated users:** `admin_settle_collector`, `collector_can_view_customer`, `collector_record_payment`, `collector_wallet_balance`, `current_fawzinet_collector_id`, and `is_fawzinet_admin`.
2. **Mutable function search_path** on `public.prevent_delete_linked_collector()`.
3. **Leaked password protection disabled** in Supabase Auth.

The functions were designed for authenticated application workflows, so their execute grants should not be blindly revoked. Each function must instead be reviewed for caller checks, object ownership, fixed search_path, and least-privilege execute grants. In particular, the collector payment and settlement functions must be tested against guessed IDs, inactive accounts, cross-user access, and concurrent payments.

## 4. Deployed Edge Functions differ from the feature-branch source

Live deployment inventory:
- `create-collector`: ACTIVE, version 2, `verify_jwt=true`.
- `send-whatsapp`: ACTIVE, version 13, `verify_jwt=true`.

The deployed `create-collector` implementation still uses the earlier single-tenant FawziNet administrator RPC and service-role operations. It is not the fail-closed version committed on this feature branch. Do not assume a GitHub change is deployed.

The deployed `send-whatsapp` implementation has a fixed Hypersender instance ID and a fixed administrator UUID allowlist. It resolves collector payments against the FawziNet tables and has no company-scoped provider settings. It must not be reused as the multi-tenant sender.

The feature-branch `create-collector` source deliberately returns HTTP 503 until tenant membership and server-side company authorization exist. This branch safeguard does not change the currently deployed Edge Function.

## 5. Supabase product/version considerations

The live project is PostgreSQL 17.12. Supabase's 2026-04-28 Data API breaking-change notice states that newly created public tables may require explicit grants to become reachable through the Data API; RLS is separate from table grants. Every new tenant table must therefore be reviewed for both grants and RLS before browser access is enabled.

The Supabase CLI v3 breaking-change notice (2026-11-04) changes hosted command defaults and requires explicit confirmation for hosted changes. Do not run deployment or migration commands against production without explicitly selecting the intended target and reviewing the operation.

## 6. Required next steps before a tenant migration

1. Complete the remaining schema evidence: constraints, indexes, all routine grants, all trigger metadata including Auth, storage policies/buckets, relevant Auth configuration, and exact payment/receipt reconciliation counts.
2. Review the six SECURITY DEFINER functions and fix the mutable search_path warning in a separate, tested change; preserve valid current FawziNet workflows.
3. Design the platform role, company membership, explicit support-session, and immutable audit model before adding tenant IDs.
4. Map every public business table to a company and add composite foreign keys/unique constraints to prevent cross-company references.
5. Make WhatsApp provider configuration and Wish Money payment phone company-specific and server-resolved.
6. Enforce each of the seven collector permissions in database/API operations, not only in the browser.
7. Test two distinct ISP accounts, including cross-tenant read/write denial, inactive membership, direct RPC calls, guessed IDs, payment reassignment/deletion, and concurrent payment collection.
8. Keep PR #7 Draft and production `main` unchanged until the above tests pass and a separate production rollout is explicitly approved.

## 7. Verification status

This is a read-only evidence snapshot, not a claim that the tenant architecture is implemented. No executable migration was generated from this inventory. The absence of Storage buckets and Auth hook relations is based on the queried live metadata; confirm any external provider configuration separately in the Supabase Dashboard.


## 8. Financial relationship and billing checks

A second read-only reconciliation query returned:
- 13 payment rows.
- 0 receipt rows.
- 0 payments referencing a missing invoice.
- 0 payments whose collector differs from the customer's current assigned collector.
- 0 invoices with a NULL total.
- 0 invoice rows whose stored total differs from `subtotal - discount_amount + fee`.
- The browser-referenced `reset_subscription_billing` RPC was not found in the live `public` function catalog.

The zero receipt count means the current live payment flow is not maintaining rows in `public.receipts`; do not invent or backfill receipt rows without a separate product decision. Printed/WhatsApp payment receipts should be tied to the authoritative `payments` record.

The live `invoices.total` column is an ordinary numeric column in the current schema inventory (not a generated column). Its values currently reconcile to the subtotal/discount/fee formula, but the application/database write path must be inspected to identify which layer maintains that invariant. This is a material difference from an earlier schema snapshot and must be resolved against the live schema before writing migrations.

The missing `reset_subscription_billing` RPC is an unresolved discrepancy between the repository source audit and the live database. Before using that workflow, trace the current UI call and confirm whether it is expected to fail or whether the function exists under a different schema/name. Do not create a replacement RPC based on its name alone.


## 9. Additional live privilege and dependency audit — 2026-12-28

A second catalog pass verified the effective table ACLs with `has_table_privilege` and inspected `pg_class.relacl`, routine ACLs, Auth-table triggers, event triggers, and cron schema availability.

### Critical table-privilege finding

The following public business tables still grant `TRUNCATE` and `TRIGGER` to API roles (`anon`, `authenticated`, and `service_role`): 
- `customers`
- `collectors`
- `services`
- `customer_services`
- `invoice_items`
- `receipts`
- `expenses`
- `collector_wallet_transactions`
- `whatsapp_broadcast_logs`

The `invoices` and `payments` tables do not currently grant those two privileges to these roles. Their ACLs are already more restricted.

The `anon` ACL on the affected tables is primarily `Dxtm` (TRUNCATE, REFERENCES, TRIGGER); it does not itself grant ordinary row SELECT/INSERT/UPDATE/DELETE. The `authenticated` ACL generally includes ordinary DML plus `Dxtm`, with effective row access still subject to RLS. The key issue is that PostgreSQL `TRUNCATE` is not governed by row-level security, so RLS must not be treated as protection against this privilege. The TRIGGER table privilege controls permission to create triggers; it is not required for existing triggers to fire during ordinary DML.

A review-only SQL proposal was updated at `supabase/security_hardening_billing_grants.sql` to revoke only `TRUNCATE` and `TRIGGER` from `anon`, `authenticated`, and `service_role` across all 11 public business tables. It preserves existing DML grants and RLS policies. **The full 11-table proposal has not been applied as written.** The latest effective-privilege query confirms that `invoices` and `payments` already lack these privileges, consistent with `supabase/README.md` documenting a prior manual hardening limited to those two tables. The other 9 tables listed above still retain the privileges. Before applying it, verify that no trusted maintenance workflow depends on API-role trigger creation or truncation. After an approved application, run the included `has_table_privilege` verification query and re-test the browser and server workflows.

### Routine ACL and search-path findings

- Six SECURITY DEFINER functions have explicit EXECUTE grants to `authenticated`: `collector_wallet_balance`, `is_fawzinet_admin`, `current_fawzinet_collector_id`, `collector_can_view_customer`, `collector_record_payment`, and `admin_settle_collector`.
- `prevent_delete_linked_collector()` is SECURITY INVOKER, executable only by postgres in its explicit ACL, but has no pinned `search_path` setting. Its body currently references no non-pg_catalog objects; still harden it in a separately tested change rather than bundling it with the tenant migration.
- The trigger functions `update_invoice_payment()` and `set_updated_at()` are SECURITY INVOKER with an empty search_path. Existing trigger execution remains independent of callers holding the table-level TRIGGER privilege.

### Auth, event-trigger, and cron metadata

- No non-internal triggers were found on `auth.users` or `auth.identities` in the inspected database.
- The listed event triggers are Supabase/PostgREST internal maintenance hooks; do not modify them as part of the collector feature.
- The `cron` schema and `cron.job` relation were not present in this project's queried catalog. No database cron-job inventory can therefore be claimed from this query.
- No Storage buckets were returned in the earlier Storage inventory. This remains a read-only observation, not proof that external object storage or external WhatsApp provider configuration is absent.

### Current change boundary

The new privilege proposal and this evidence are committed only to `feature/collector-management-permissions`. No SQL was executed against the live project, no grants were changed, and no production data or deployments were modified. Keep PR #7 Draft until the privilege proposal is reviewed, its impact is confirmed, and all required tests are run.


## 10. Final catalog reconciliation — 2026-12-28 (latest read-only pass)

The live public catalog was re-queried after the earlier inventory text was written. The current exact counts are:

- 11 public business tables; RLS enabled on all 11; FORCE RLS disabled on all 11.
- **17 public RLS policies** (correcting the earlier stale count of 18 above).
- 14 foreign-key constraints and 25 indexes across the 11 public tables.
- 6 public triggers: one linked-collector delete guard, two updated-at triggers, and three payment recalculation trigger events (INSERT/UPDATE/DELETE).
- 9 public routines: 6 SECURITY DEFINER and 3 SECURITY INVOKER.
- The six SECURITY DEFINER routines are `admin_settle_collector`, `collector_can_view_customer`, `collector_record_payment`, `collector_wallet_balance`, `current_fawzinet_collector_id`, and `is_fawzinet_admin`.
- `prevent_delete_linked_collector()` remains SECURITY INVOKER with no pinned search_path; the other two trigger routines have an empty search_path.
- API roles still hold TRUNCATE and TRIGGER privileges on these 9 public tables: `collector_wallet_transactions`, `collectors`, `customer_services`, `customers`, `expenses`, `invoice_items`, `receipts`, `services`, and `whatsapp_broadcast_logs`. This remains a review finding only; no grant was changed.
- The payment RPC remains callable by `authenticated` and does not enforce `allow_partial_collect`; tenant membership is still absent from its authorization path.

This reconciliation is metadata/catalog evidence only. No SQL writes, migration execution, Auth changes, Edge Function deployments, or production releases were performed. The proposed grant hardening remains unexecuted and must be tested in a separate development database before any production decision.


### Clarification on partial grant hardening

The repository README records that the TRUNCATE/TRIGGER hardening for `invoices` and `payments` was manually applied to the live project. The latest live ACL query independently confirms those two tables no longer grant these privileges to the inspected API roles. The review-only SQL file covers all 11 tables, but it has not been applied in full: the remaining 9 tables listed above still grant TRUNCATE and TRIGGER to API roles. Do not re-run the full script blindly; first review the remaining service-role dependencies and test the intended grants in a disposable development environment.


## 11. Cross-schema inventory reconciliation — read-only, 2026-12-28

A separate catalog pass covered every non-system schema (not only `public`). The database exposes these nine schemas: `auth`, `extensions`, `graphql`, `graphql_public`, `public`, `realtime`, `storage`, `supabase_migrations`, and `vault`.

Relations found in the inspected schemas:
- `auth`: 27 tables.
- `extensions`: 2 views.
- `public`: 11 tables.
- `realtime`: 1 partitioned table and 2 tables.
- `storage`: 10 tables.
- `supabase_migrations`: 1 table.
- `vault`: 1 table and 1 view.

Additional findings:
- No Auth schema triggers were found.
- No Storage buckets and no Storage RLS policies were found.
- `pg_cron` is not installed, so there is no pg_cron job inventory to inspect.
- The public schema contains 9 routines; 6 are SECURITY DEFINER and all 6 are executable by `authenticated`.
- Supabase Security Advisor reports those 6 SECURITY DEFINER routines as callable by signed-in users, plus one mutable-search_path warning for `prevent_delete_linked_collector()`, and a warning that leaked-password protection is disabled.
- `collector_record_payment()` validates invoice ownership by assigned collector and prevents overpayment, but does **not** check the collector's `allow_partial_collect` permission before accepting a partial amount.
- `collector_can_view_customer()` checks assignment and outstanding invoice presence, but it does not consult a typed permission record; this confirms the current permission UI is not a complete server authorization layer.
- `admin_settle_collector()` and `is_fawzinet_admin()` remain tied to the single FawziNet admin identity. They must be redesigned around company membership/platform roles before any multi-tenant rollout.

No secrets, Vault values, Auth password hashes, or customer financial rows were read by this catalog pass. This is metadata and routine-definition review only. No database writes or configuration changes were made.


## 12. Latest live reconciliation — after the 19:50 UTC check

A fresh read-only query against the active project reconfirmed the live billing schema and current aggregate counts:

- `invoices.total` is a **generated ALWAYS** numeric column. This supersedes the earlier note in section 8 that described it as an ordinary numeric column; the earlier inventory was stale.
- 21 payment rows and 0 receipt rows.
- 0 payments reference a missing invoice.
- 0 invoices have a NULL total.
- 0 invoices differ from `subtotal - discount_amount + fee`.

No payment or receipt rows were changed. The generated-column result also means browser and server invoice creation must omit `total` from INSERT/UPDATE payloads and let PostgreSQL calculate it.

A read-only check of `whatsapp_broadcast_logs` found 156 rows: 151 `queued` and 5 `sent`. This is an acceptance/logging count, not a delivery count. See `docs/whatsapp-delivery-status-audit-2026-12-28.md` for the queue-status issue and the safe follow-up design.

No SQL writes, Auth changes, Edge Function deployments, merges, or production deployments were performed in this reconciliation.

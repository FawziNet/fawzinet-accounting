# Multi-tenant security foundation — audit and implementation plan

## Scope and safety boundary

This document is an engineering plan for the ISPInvoices multi-tenant architecture and the FawziNet Accounting collector work. It does not change the database, deploy an Edge Function, alter production data, or change the production branch.

All implementation and validation must remain on `feature/collector-management-permissions` (or a dedicated child branch) until reviewed. Do not apply SQL to the production Supabase project.

## Repository evidence reviewed

Reviewed on `feature/collector-management-permissions`:

- `supabase/collector_permissions.sql`
- `supabase/collectors.sql`
- `supabase/functions/create-collector/index.ts`
- `supabase/hypersender_whatsapp.sql`
- `index.html` (collector-management implementation)

The repository's README contains no schema inventory, and no canonical full database schema/migration file was found at the expected paths. Therefore this audit is not a complete database inventory. The live Supabase schema and every table's RLS policies still need to be exported/read in a safe, read-only way before writing a tenant migration.

## Confirmed risks in the reviewed SQL and Edge Function

1. `collectors.sql` creates an all-authenticated-users policy with unconditional `USING (true)` and `WITH CHECK (true)`. This is not safe for a multi-tenant system and must not be applied as-is.
2. `collector_permissions.sql` uses a hard-coded FawziNet administrator UUID allowlist. This cannot authorize administrators of other ISP tenants.
3. The current collector self-read policy only limits reading the collector's own active row. It does not by itself revoke the Supabase Auth session or prove that access to every other table/API is blocked when a collector is deactivated.
4. `create-collector` uses a hard-coded administrator allowlist and service-role access. It is not tenant-aware; it must derive the caller's company and role from trusted database membership, not client-supplied company IDs.
5. `whatsapp_broadcast_logs` is scoped by `user_id`, not by company/tenant. It needs a company boundary and an explicit policy for which company/reseller owns each WhatsApp connection and delivery log.
6. Collector permission values currently live in JSONB. They are UI-visible settings, not a complete authorization boundary until all protected database operations and Edge Functions enforce them server-side.

## Target tenant model

Use explicit tenant ownership and membership:

- `companies`: one row per ISP tenant; FawziNet is one company and the platform owner.
- `company_memberships`: links an Auth user to a company with a role and active state. Suggested roles: `company_admin`, `collector`, and narrowly scoped operational roles if later required.
- `company_id`: required tenant key on every tenant-owned business record, including customers, services, invoices, invoice items, payments, receipts, expenses, collectors, WhatsApp logs, and any other tenant-owned records discovered in the full schema.
- Foreign keys and uniqueness constraints must prevent cross-company references (for example, an invoice for company A cannot reference a customer from company B).
- Company identity must come from the authenticated user's active membership, never from an untrusted request parameter.
- FawziNet platform Super Admin access must be separate from tenant membership. Platform administration can manage company accounts; tenant data access should require an explicit, audited support-entry mechanism and must not be silently inherited by every platform user.

## Authorization rules

1. Every tenant query and mutation is constrained by the active `company_id` resolved server-side from membership.
2. Company admins can manage only their own company's records, users, collectors, permissions, and integrations.
3. Collectors can access only their own company's permitted records and operations.
4. Inactive memberships and inactive collectors are denied at the database/API boundary, not merely hidden in the UI.
5. Each of the seven collector permissions must be checked server-side at the operation it controls:
   - `view_only_due_invoices`
   - `view_dashboard_values`
   - `can_create_invoice`
   - `allow_partial_collect`
   - `can_create_invoice_with_auto_renew`
   - `can_view_transactions_mobile`
   - `is_super_collector`
6. `is_super_collector` must remain a role/permission within one company; it must never grant platform-wide or cross-tenant access.
7. Service-role Edge Functions must authenticate the caller, resolve active membership, enforce role/permission and company scope, validate all referenced record ownership, and write audit events for sensitive actions.
8. WhatsApp provider credentials, phone numbers, templates, and logs must be isolated by company (and by reseller only if the product later explicitly supports reseller-owned connections).

## Safe migration sequence (not yet implemented)

1. Obtain a complete read-only schema and RLS inventory from the actual Supabase project: tables, columns, primary/foreign keys, unique constraints, triggers, functions, grants, and all policies. Do not expose secrets or service-role keys.
2. Map every existing FawziNet row to the FawziNet company in a reviewed backfill plan. Do not infer ownership from names or user input.
3. Create tenant tables and nullable `company_id` columns in a development-only migration. Add indexes and composite foreign keys/uniqueness where needed.
4. Backfill existing FawziNet data in a transaction in an isolated development database; verify every tenant-owned row has exactly one company.
5. Add and test RLS policies using active memberships and company scope. Only then make `company_id` NOT NULL.
6. Refactor browser queries and Edge Functions to use the authenticated tenant context and server-side permission checks.
7. Test cross-tenant read/write denial, inactive account denial, privilege escalation attempts, foreign-key isolation, and all seven permission combinations.
8. Review the migration and test evidence before any production approval. Production rollout requires a separate explicit approval and a backup/rollback plan.

## Current blocker

The repository does not contain a complete schema snapshot. Do not invent the table list or generate a production migration from the partial SQL files above. The next engineering step is a read-only schema/RLS export from the development Supabase project (or a sanitized schema dump), followed by a table-by-table tenant ownership map.

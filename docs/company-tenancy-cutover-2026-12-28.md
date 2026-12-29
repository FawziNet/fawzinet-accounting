# ISPInvoices tenant-isolation cutover — live-schema draft

**Branch:** `feature/collector-management-permissions`  
**SQL:** `supabase/review/company_tenancy_cutover.sql`  
**Status:** Drafted against a read-only live schema inventory; not applied. Disposable PostgreSQL CI execution is being added.  
**Production:** No data, schema, Auth, RLS, Edge Function, secret, or deployment changes.

## What the cutover now defines

- Bootstraps the existing FawziNet tenant and the already verified owner account as the Platform Super Admin + FawziNet Company Admin.
- Backfills the existing 11 business tables into FawziNet without changing invoice/payment/customer values.
- Replaces global service-name, invoice-number, and payment-receipt uniqueness with company-scoped uniqueness.
- Adds composite foreign keys so a customer, invoice, collector, payment, service, receipt, or wallet row cannot reference a parent in another ISP.
- Adds a server-side company assignment trigger. Browser writes inherit the caller's active company; attempts to submit another company's ID are rejected.
- Replaces all existing public-table policies with company-admin / explicit support-session policies and narrow collector read policies.
- Forces RLS on all 11 tenant-owned tables.
- Restricts company creation and initial Company Admin assignment to the Platform Super Admin RPC.
- Adds one-hour, reason-recorded Platform Super Admin support sessions and append-only audit events.
- Makes collector payment RPC tenant-aware and denies partial payment unless `allow_partial_collect` is explicitly enabled.

## Verified live table relationships included

The live inventory contains: `customers`, `customer_services`, `services`, `collectors`, `invoices`, `invoice_items`, `payments`, `receipts`, `expenses`, `collector_wallet_transactions`, and `whatsapp_broadcast_logs`.

Composite ownership constraints cover:
- customers → collectors
- customer_services → customers / services
- invoices → customers
- invoice_items → invoices
- payments → invoices / collectors
- receipts → customers / invoices
- collector_wallet_transactions → collectors / payments
- whatsapp_broadcast_logs → customers

## Release blockers that remain

This is not yet a safe production cutover. The SQL has not been executed against a disposable PostgreSQL database, so syntax, trigger interaction, policy recursion, and all FK validation must be tested before deployment.

Two currently deployed Edge Functions are not tenant-aware:
- `create-collector` is active in production and still uses the legacy FawziNet admin check. The feature branch now creates the Auth identity through the server Admin API and links it through `public.create_company_collector`, which derives the caller's company from authenticated membership and permits only the `collector` role. Failed linking triggers Auth-user cleanup. This path is branch-only and must pass the disposable PostgreSQL tests before any deployment. Collector Supervisor provisioning remains disabled until its scoped management rules are implemented.
- `send-whatsapp` still uses the legacy fixed sender/provider configuration. It must derive company settings from the authenticated company and never accept a browser-supplied company ID as authority. No messages may be sent during this migration.

The browser UI still needs a company-aware Platform Super Admin company-creation flow, company-scoped settings, and secure per-company WhatsApp/Wish Money configuration. The cutover SQL does not make those UI flows appear automatically.

## Required validation before release

1. Execute Phase 1 + this cutover only on a disposable test database with representative schema and data.
2. Verify the existing FawziNet dataset backfills completely and all financial totals remain unchanged.
3. Test two companies with separate admins and collectors against every table, RPC, Edge Function, and direct REST call.
4. Test guessed foreign UUIDs, cross-company foreign keys, suspended companies, inactive memberships, expired support sessions, and role escalation attempts.
5. Test payment trigger totals, partial-payment denial, concurrent collection, collector settlement, and wallet balance.
6. Refactor and test both Edge Functions and all browser queries before changing production.

**Important:** Passing the static GitHub guard only verifies that the draft retains its security invariants. It does not execute PostgreSQL or prove the migration safe.

## Non-negotiable customer-data preservation gate (owner instruction, 2026-12-28)

The owner has explicitly prohibited modifying, deleting, moving, or changing any subscriber/customer record or any linked subscription, invoice, payment, or receipt data.

Accordingly:
- A customer-only export is not a complete database backup and does not authorize a production cutover.
- The current draft's addition/backfill of `company_id` on existing customer and related business rows counts as modifying those records, even if names, phones, and prices are preserved. **That step is not authorized for production in its current form.**
- Before any production work, obtain and verify a complete recoverable backup covering the schema and all business tables, including customers, customer_services, invoices, invoice_items, payments, receipts, expenses, collectors, wallet transactions, and WhatsApp logs.
- Redesign tenant ownership so that no existing customer or financial row is updated, deleted, moved, or rewritten. If a sidecar ownership map or future-write-only model cannot provide complete RLS, foreign-key, and API isolation, stop and report the blocker rather than weakening security.
- No production SQL, RLS/policy change, Auth change, Edge Function deployment, or merge is permitted until the owner explicitly approves a reviewed plan that proves the preservation requirement.
- The disposable PostgreSQL CI fixture is synthetic and does not constitute a production backup or a full Supabase staging test.

This gate supersedes any earlier wording in this document that could be read as permission to backfill or update existing production customer rows.

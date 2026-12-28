# ISPInvoices — Phase 2 bootstrap preflight (read-only)

**Date:** 2026-12-28  
**Branch:** `feature/collector-management-permissions`  
**Status:** Read-only live inventory completed; no Phase 2 data changes made.  
**Production impact:** None. The only live database operations performed for this report were SELECT queries.

## Results observed in the live project

| Check | Result |
|---|---:|
| Auth users | 3 |
| Confirmed Auth users | 3 |
| Existing fixed FawziNet admin identity exists and is confirmed | Yes |
| Collector rows | 1 |
| Active collectors | 1 |
| Collector rows with `auth_user_id` | 0 |
| Orphan collector/Auth links | 0 |
| Customers | 145 |
| Invoices | 145 |
| Payments | 21 |
| Receipts | 0 |

The existing `public.is_fawzinet_admin()` function is still based on one fixed Auth UUID plus the matching confirmed email. The referenced identity currently exists and is confirmed. This is suitable as a verified bootstrap source for a reviewed FawziNet membership seed, but the function itself is not a tenant-aware authorization model and must not be reused as the general company-admin check.

## Important blocker: collector identity mapping

There is one active collector record, but its `auth_user_id` is NULL. Therefore, there is no database-backed evidence identifying which of the three Auth users owns that collector login. Do not guess based on email, display name, or the number of Auth users. Before mapping the collector to a membership, the account must be explicitly and reliably linked to the collector record through the intended account-provisioning workflow.

Until that link exists, the Phase 2 script must not create a collector membership for an arbitrary Auth user. The existing collector row and its customer assignments must remain intact.

## Relationship inventory

Current foreign keys observed:

- `customer_services.customer_id → customers.id`
- `customer_services.service_id → services.id`
- `customers.collector_id → collectors.id`
- `invoices.customer_id → customers.id`
- `invoice_items.invoice_id → invoices.id`
- `payments.invoice_id → invoices.id`
- `payments.collector_id → collectors.id`
- `receipts.invoice_id → invoices.id`
- `receipts.customer_id → customers.id`
- `collector_wallet_transactions.collector_id → collectors.id`
- `collector_wallet_transactions.payment_id → payments.id`
- `collector_wallet_transactions.created_by → auth.users.id`
- `whatsapp_broadcast_logs.customer_id → customers.id`
- `whatsapp_broadcast_logs.user_id → auth.users.id`

These relationships must be converted to tenant-safe composite foreign keys only after a two-company development database is available and all existing relationships are checked against company ownership. The current inventory does not authorize a live migration.

## Phase 2 sequencing decision

1. Bootstrap exactly one FawziNet company using the verified existing admin identity, but only in a disposable development database first.
2. Create the FawziNet company-admin membership for that identity.
3. Do not seed a collector membership until the existing collector row has a verified Auth account link.
4. Backfill company ownership parent-first and assert zero NULL ownership values, zero cross-company references, and unchanged row counts.
5. Add composite unique keys and foreign keys only after those assertions pass.
6. Keep production RLS policies, Auth users, Edge Functions, and business rows untouched until the complete two-company test suite passes.

## Reproducible read-only SQL

The queries used for the preflight are preserved in:

`supabase/review/company_tenancy_phase2_preflight_readonly.sql`

It contains SELECT-only checks for the fixed admin identity, row counts, foreign-key inventory, orphan relationships, and invoice generated-column metadata. It is not a migration and makes no data changes.

## Release status

- Phase 1 static CI guard: passed on commit `f5c6d1672af54869134df0da5841b8bcee1c85ac`.
- Phase 2 live preflight: read-only checks completed.
- Company isolation: not implemented or proven.
- Collector account-to-Auth mapping: unresolved.
- No SQL DDL/backfill, Auth changes, Edge Function deployment, WhatsApp test, PR merge, or production deployment was performed.

# Live Supabase read-only security inventory — 2026-12-28

**Project:** `fawzinet-accounting` (`rkwkbxkqxmzycqprunqd`), PostgreSQL 17.12  
**Source:** live Supabase metadata, read-only SQL, Supabase Edge Function inspection, and Supabase Security Advisor.  
**Safety:** No database writes, Auth changes, Edge Function deployments, branch merges, or production deployments were performed.

## 1. Live database inventory

- 11 public base tables were found: `collector_wallet_transactions`, `collectors`, `customer_services`, `customers`, `expenses`, `invoice_items`, `invoices`, `payments`, `receipts`, `services`, and `whatsapp_broadcast_logs`.
- RLS is enabled on all 11 tables.
- `FORCE ROW LEVEL SECURITY` is disabled on all 11 tables.
- 18 public RLS policies were found. They are currently single-tenant FawziNet policies; they do not implement company membership or company_id isolation.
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

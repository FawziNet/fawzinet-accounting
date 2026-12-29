# Collector authorization review — live database vs feature branch
**Date:** 2026-12-28  
**Scope:** Read-only review of live PostgreSQL function definitions, RLS policies, live columns, and feature-branch collector UI/SQL/Edge Function source.  
**Changes made to Supabase:** None.

## Critical result: collector permissions are not currently enforced as a complete server-side policy

The live `collectors` table currently has these columns: `id`, `name`, `phone`, `is_active`, `created_at`, `auth_user_id`, and `login_email`. There is no `permissions` JSONB column and no company/tenant membership column. The feature branch's collector permissions UI therefore cannot be treated as backed by the live schema.

### 1. Partial collection is accepted without checking the partial-payment permission

Live `public.collector_record_payment(uuid,numeric,text,text)`:
- Resolves the authenticated collector using `current_fawzinet_collector_id()`.
- Verifies that the invoice belongs to a customer assigned to that collector.
- Locks the invoice and prevents collection above the remaining balance.
- Inserts the payment and wallet transaction.
- Does **not** read or enforce `allow_partial_collect`.

As a result, any authenticated collector able to call this RPC can submit a partial amount even if the UI hides/disables partial collection. This must be fixed in the database function before the permission can be called effective. The check must be server-side, default-deny, and covered by a direct RPC negative test.

### 2. Customer visibility is hard-coded to unpaid invoices, not a configurable permission

Live `collector_can_view_customer(uuid)` returns true when the customer is assigned to the current collector and has at least one invoice with amount_paid < total. It does not consult `view_only_due_invoices` or any stored permission setting. The current behavior is a fixed unpaid-customer visibility rule, not a configurable permission implementation.

### 3. Other collector permissions have no live storage/enforcement evidence

The live schema contains no `collectors.permissions` field and the reviewed live RPCs do not enforce:
- `view_dashboard_values`
- `can_create_invoice`
- `allow_partial_collect`
- `can_create_invoice_with_auto_renew`
- `can_view_transactions_mobile`
- `is_super_collector`

The seven UI switches must remain read-only or disabled until the database/API enforcement is implemented. Do not rely on client-side checks.

### 4. Existing FawziNet access model is not multi-tenant

All 18 live public policies are scoped to the fixed FawziNet administrator or the current FawziNet collector. There are no company IDs or company memberships. The policy on `whatsapp_broadcast_logs` is scoped by `auth.uid()`, not by company. These policies cannot be repurposed as ISPInvoices tenant isolation by simply adding a company selector.

### 5. Security review of current privileged routines

The six authenticated-callable SECURITY DEFINER routines have a fixed `search_path` setting (the admin predicate intentionally uses an empty path; the others use `public`). This reduces search-path hijacking risk, but does not replace authorization checks:
- `admin_settle_collector` checks the FawziNet admin predicate and locks the collector row before settling.
- `collector_record_payment` checks current collector identity and assigned-customer ownership, but omits the partial-collection permission.
- `collector_can_view_customer` implements fixed assignment/unpaid-invoice visibility.
- `collector_wallet_balance` restricts output to the admin or the same collector ID.
- `current_fawzinet_collector_id` resolves only an active collector linked to auth.uid().
- `is_fawzinet_admin` uses a fixed owner UUID/email identity check.

The trigger function `prevent_delete_linked_collector()` has no pinned search_path setting and is the mutable-search-path Security Advisor finding. A small isolated fix should set a safe search_path (prefer empty path with fully-qualified references) and be regression-tested before any tenant migration.

### 6. Current data integrity checks

Read-only checks found:
- 13 payment rows, 0 receipt rows.
- No payment points to a missing invoice.
- No payment collector assignment mismatches were found against the customer's current collector assignment.
- Invoice totals currently reconcile to subtotal - discount + fee.
- No `reset_subscription_billing` function exists in the live public schema, despite the repository browser source referencing that RPC.

Do not create historical receipt rows or invent a replacement reset function based on these counts/names. Confirm expected receipt and reset behavior with the product owner before changing the model.

## Safe implementation plan

1. Keep all seven permission controls read-only/disabled until each is enforced server-side.
2. Define the exact semantics for each permission and default behavior (deny by default).
3. Build company and active membership tables, and migrate ownership for every business table.
4. Replace FawziNet-specific identity helpers with server-derived active company membership, retaining a separately controlled platform Super Admin role.
5. Enforce collector permissions in the payment, customer visibility, invoice creation, dashboard aggregation, mobile transaction and auto-renew paths.
6. Test each permission through direct SQL/RPC/API requests, not only through the browser.
7. Test with two companies, an inactive collector, a guessed foreign invoice UUID, a partial payment when disabled, an overpayment, and concurrent payment requests.
8. Only after tests pass, enable the relevant UI controls and provision collector accounts via a tenant-aware Edge Function.

**Status:** Findings committed to the feature branch for review. No live SQL or deployment was performed.
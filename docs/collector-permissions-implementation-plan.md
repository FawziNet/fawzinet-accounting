# Collector permissions — implementation contract and test plan

**Status:** Engineering specification; not an executable migration.  
**Branch:** `feature/collector-management-permissions`  
**Production impact:** None. Do not apply SQL, change Auth settings, deploy Edge Functions, merge, or alter production from this document.

## 1. Verified live baseline (2026-12-28)

- Live `public.collectors` columns: `id`, `name`, `phone`, `is_active`, `created_at`, `auth_user_id`, `login_email`. There is no `permissions` or `company_id` column.
- The current browser UI displays seven permission switches as disabled/read-only. The code reads `collector.permissions`, but the live schema has no corresponding column.
- `collector_record_payment(uuid,numeric,text,text)` checks that the caller is an active collector and that the invoice belongs to a customer assigned to that collector. It does **not** enforce `allow_partial_collect`.
- `collector_can_view_customer(uuid)` applies a fixed assigned-customer/outstanding-invoice rule. It does not evaluate `view_only_due_invoices` as a configurable stored capability.
- The live app uses direct browser table reads/writes and has no `company_id` tenant context. The live RLS policies are FawziNet-specific, not a multi-company membership model.
- The browser calls `reset_subscription_billing`, but no matching routine was found in the live `public` routine inventory. The UI already handles an RPC error; do not create a destructive routine merely to satisfy the client call.
- The payment flow writes the authoritative event to `payments`; it renders/prints a receipt and may send WhatsApp, but does not create a `receipts` row in the reviewed save path. Keep payments authoritative and do not introduce a second ledger.

These findings are based on read-only live inspection and static review of the feature branch. Re-run the inventory immediately before designing migrations.

## 2. Required identity and authorization foundation

Do not add a standalone permissions column to the current single-tenant collectors table and call the work complete. The target SaaS model requires:

1. `companies`: one row per ISP, including FawziNet.
2. `company_memberships`: trusted Auth-user-to-company membership with role and active state. Each ordinary Auth account belongs to exactly one ISP company.
3. A separate platform-role and audited support-session mechanism for platform Super Admin access. Platform status must not be inferred from tenant-admin membership, email, or browser metadata.
4. `company_id` on every tenant-owned business table, with composite foreign keys and company-scoped uniqueness to prevent cross-tenant references.
5. Server/database helpers that derive company identity from `auth.uid()` and active membership. Never trust a client-supplied company ID.
6. Explicit RLS for every table and operation. Edge Functions using service role must independently authenticate and authorize the caller and validate all referenced rows.

The seven collector capabilities are scoped to one company. `is_super_collector` is not a platform privilege and cannot bypass tenant isolation.

## 3. Permission contract

All capabilities are default-deny: missing, null, malformed, unknown, or inactive membership/collector state means deny. Accept only the seven allowlisted keys; reject unknown keys and non-boolean values. Permission changes are company-admin-only, audited, and take effect on the next server authorization check.

| Key | Allow when true | Required server-side enforcement |
|---|---|---|
| `view_only_due_invoices` | Collector list/detail access is limited to customers/invoices with a currently outstanding balance. | Customer/invoice SELECT policy or scoped query function; deny direct guessed-ID reads for fully paid/unassigned records. |
| `view_dashboard_values` | Collector can see explicitly approved dashboard financial aggregates. | Dedicated aggregate RPC/API checks capability and returns only permitted aggregates; deny raw financial table access not needed for collection. |
| `can_create_invoice` | Collector can create an invoice for a customer they are authorized to manage in the same company. | Atomic invoice-creation RPC; validate company, assignment, customer state, service/pricing inputs and invoice totals. |
| `allow_partial_collect` | Collector can accept an amount below the invoice's current outstanding balance. | Enforce inside `collector_record_payment` transaction after locking invoice; if false, reject amount below remaining balance. Never rely on UI. |
| `can_create_invoice_with_auto_renew` | Collector can use the specific approved auto-renew invoice workflow. | Dedicated server operation or explicit workflow flag checked server-side; do not grant general renewal, pricing, or customer-management authority. |
| `can_view_transactions_mobile` | Collector can view their permitted transaction history in F-K Solution. | Scoped transaction RPC/API; verify active collector, company, own collector ID, and this capability. |
| `is_super_collector` | Collector receives only the separately enumerated supervisor actions approved for their own company. | Define a finite action allowlist and check it per operation. It never grants company-admin or platform access. |

### Approved supervisor scope

The user-approved `جابي مشرف` is an optional, company-scoped collector role. When the membership role is `collector_supervisor` and the `is_super_collector` switch is ON, the supervisor may **view other collectors in that same company and monitor their collection/payment and wallet activity**.

This is read-only monitoring. It does not grant customer/subscriber reassignment, editing or deactivating collectors, creating accounts, changing permissions, settling wallets, editing invoices/payments, pricing, services, company settings, WhatsApp settings, or any platform/cross-company access. These actions remain denied. The supervisor cannot view another company's records. The seven independent permission switches retain their own meanings; `is_super_collector` is the gate for this read-only supervisor visibility.

## 4. Application workflow mapping

| Workflow | Current browser/API shape | Required target |
|---|---|---|
| Collector list/detail | Browser reads `collectors` directly. | Company-admin list; collector self-row only; all scoped by membership and company. |
| Collector create/login | Form exists; feature Edge Function fails closed with 503; live deployed function is older. | Authenticated company-admin Edge Function, membership creation, same-company validation, audit event, compensating cleanup on partial failure. |
| Collector edit/deactivate | Browser directly updates collector rows. | Narrow company-admin server operation; deactivation immediately denies database/API access, not merely UI visibility. |
| Permission display/edit | UI currently read-only; reads a non-existent live column. | Read from validated DB record; enable editing only after all seven capabilities have passing server enforcement tests. |
| Customer/invoice visibility | Browser loads broad operational datasets; helper uses fixed unpaid/assignment logic. | Company RLS + assigned-customer checks + the agreed due-only semantics. |
| Payment collection | Browser inserts payments; collector RPC exists. | All collector payment writes go through one atomic RPC; enforce assignment, active status, company, amount, remaining balance, partial permission, concurrency, and wallet ledger consistency. |
| Dashboard totals | Browser currently has direct data access. | Dedicated capability-checked aggregate endpoint; no totals leaked through broad SELECTs. |
| Mobile transaction history | No verified complete mobile transaction authorization path in this source review. | Dedicated endpoint with capability + company + collector scope. |
| Auto-renew invoice | Browser-side workflow needs complete path-by-path review. | Dedicated server-side capability gate; test manual and automatic paths separately. |
| Reset billing | Browser invokes missing `reset_subscription_billing` RPC. | Keep unavailable until a separate, explicitly approved, company-scoped, audited, backup/rollback-protected admin operation is designed. Never expose it to collectors. |

## 5. Required database/RPC behavior

### `collector_record_payment`

Before changing the function, inspect its full dependency graph, grants, trigger behavior, indexes, constraints, and all call sites. The target transaction must:

1. Resolve active Auth user, active company membership, and active collector record from trusted database state.
2. Resolve and lock the invoice and customer; verify both belong to the caller's company and the customer is assigned to this collector (unless an explicitly approved supervisor action applies).
3. Recompute the outstanding balance under lock.
4. Reject non-positive amounts and amounts greater than the outstanding balance.
5. If amount is less than the outstanding balance, require `allow_partial_collect = true`; otherwise reject with a stable permission error.
6. Insert exactly one payment and corresponding wallet transaction atomically, with idempotency protection against duplicate submissions.
7. Let the database payment trigger remain the sole writer of `invoices.amount_paid` and `status`.
8. Return the saved payment identifier and authoritative remaining balance; do not create an independent receipt ledger.
9. Record a security/audit event for denied or sensitive actions without exposing another tenant's record existence.

### Receipt/WhatsApp boundary

- A successful office collection must retain the separate print-receipt action.
- WhatsApp remains a separate optional action; do not send automatically for office payments.
- Payment confirmation messages are sent from the FawziNet administrator's configured sender, not the collector's personal WhatsApp.
- Wish Money payment destination and WhatsApp sender credentials are distinct settings.
- If persistent receipt rows are later required, link each receipt to its source payment and enforce one-to-one/idempotent creation after inspecting existing historical receipt rows.

## 6. Acceptance and negative tests

Run in a disposable development Supabase project with at least two companies, two company admins, and collectors in each company. Do not use production data or credentials.

### Identity and tenant isolation
- Missing, inactive, or ambiguous membership is denied.
- Company A cannot SELECT/INSERT/UPDATE/DELETE Company B rows, including by guessed UUID.
- Cross-company customer, service, invoice, payment, collector, receipt, and wallet references fail composite FK validation.
- Deactivated collector and membership lose access immediately through REST, RPC, and Edge Functions.
- Platform Super Admin cannot access tenant financial data without an explicit active support session; every support action is attributed and audited.

### Each permission — allowed and denied
- Toggle each capability true and verify only the stated action succeeds.
- Toggle it false, null it, remove it, corrupt its type, and verify the action is denied.
- Unknown permission keys are rejected.
- `allow_partial_collect=false`: direct RPC partial payment rejected even if the browser is bypassed; full settlement allowed.
- `allow_partial_collect=true`: valid partial payment allowed, overpayment and zero/negative amount rejected.
- Concurrent collectors cannot over-collect the same invoice; totals and wallet entries remain consistent.
- `view_dashboard_values=false`: dashboard aggregate endpoint denied and raw tables do not leak equivalent totals.
- `can_create_invoice=false`: direct RPC/Edge Function invoice creation denied.
- `can_create_invoice_with_auto_renew=false`: auto-renew path denied independently of ordinary invoice creation.
- `can_view_transactions_mobile=false`: direct mobile history endpoint denied.
- `is_super_collector=true`: only the approved supervisor action allowlist works; cross-company and platform actions remain denied.

### Operational regressions
- Company admins retain normal subscriber, service, invoice, expense, payment, archive, and reminder workflows within their own company.
- Payment trigger recalculates only the correct invoice; update/reassignment recalculates both old and new invoice safely.
- Office payment still exposes print; WhatsApp remains optional and sender is the company-configured admin sender.
- No WhatsApp Broadcast feature is introduced.
- Missing reset RPC remains a safe, clearly reported failure; no destructive fallback is added.
- Edge Function provisioning remains fail-closed until the new membership model is implemented and tested.

## 7. Safe delivery sequence

1. Complete live schema inventory including non-public schemas, views, materialized views, constraints, indexes, triggers, grants, Storage buckets/policies, Auth hooks, cron/jobs, and all deployed Edge Function versions.
2. Reconcile historical receipts and confirm all RPC/function dependencies and call sites.
3. Build the company/membership/platform support model in a disposable development Supabase project.
4. Add company ownership, composite constraints, RLS, and audited platform support access.
5. Implement and test each permission in database/API boundaries, starting with the critical partial-payment denial.
6. Refactor Edge Functions and browser data paths to server-derived company scope.
7. Enable permission editing only after all acceptance tests pass.
8. Prepare a separate production rollout plan with backup, rollback, monitoring, and explicit owner approval.

**No production migration, function deployment, Auth setting change, merge, or production deployment is authorized by this plan.**


## 8. Additional live function/grant review (read-only, 2026-12-28)

The current live definitions and effective EXECUTE role inventory were re-read after this plan was drafted:

| Function | Live behavior / concern |
|---|---|
| `collector_record_payment(uuid,numeric,text,text)` | SECURITY DEFINER, `search_path=public`, EXECUTE granted to `authenticated`. Validates active collector lookup, assigned customer, positive amount, and no overpayment; locks the invoice row; inserts payment and wallet transaction. It does not check partial-payment permission or an explicit company membership. |
| `collector_can_view_customer(uuid)` | SECURITY DEFINER, `search_path=public`, EXECUTE granted to `authenticated`. Returns true for an assigned customer with any outstanding invoice; fixed behavior, no configurable permission lookup. |
| `current_fawzinet_collector_id()` | SECURITY DEFINER, `search_path=public`, EXECUTE granted to `authenticated`. Resolves an active collector by `auth.uid()`; no company membership is involved. |
| `collector_wallet_balance(uuid)` | SECURITY DEFINER, `search_path=public`, EXECUTE granted to `authenticated`. Returns a balance only when caller is the hard-coded FawziNet admin or the requested collector is the caller's own active collector. Preserve this boundary in the tenant refactor. |
| `admin_settle_collector(uuid,numeric,text)` | SECURITY DEFINER, `search_path=public`, EXECUTE granted to `authenticated`. Calls the hard-coded FawziNet admin predicate, locks the collector row, checks wallet balance, and inserts a settlement. Must become company-admin scoped and audited under the tenant model. |
| `is_fawzinet_admin()` | SECURITY DEFINER, empty search path, EXECUTE granted to `authenticated`. Uses a fixed owner UUID/email and excludes users present in collectors. This is a single-owner FawziNet predicate, not a tenant-admin or platform-role system. |
| `update_invoice_payment()` | Trigger function, not executable by API roles in the inspected ACL. Uses an empty search path and recalculates invoice paid amount/status from payments. Preserve it as the sole total writer; test payment insert, update, reassignment, and delete. |
| `prevent_delete_linked_collector()` | Trigger function; no SECURITY DEFINER. Its live definition has no pinned search_path, matching the Security Advisor finding. Pin a safe search_path during a reviewed hardening migration; do not alter trigger behavior. |

The payment RPC's row lock serializes collections against the same invoice, but the new partial-permission check must happen after lock acquisition and against the current remaining amount. Verify lock ordering and trigger behavior under concurrent attempts. The RPC's current explicit search_path is `public`; before retaining SECURITY DEFINER, qualify all sensitive objects and use a hardened fixed search_path appropriate to the final function body.

The grant inventory does **not** justify revoking EXECUTE from every authenticated caller indiscriminately: the collector mobile workflow may depend on the payment and balance functions. Keep required RPC access narrowly granted and make the function itself enforce identity, tenant, role, and capability checks. Test direct RPC access as admin, assigned collector, unassigned collector, inactive collector, and ordinary authenticated user.

No function or grant was changed as part of this review.

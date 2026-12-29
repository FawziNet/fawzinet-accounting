# ISPInvoices — company tenancy foundation (Phase 1 review package)

**Branch:** `feature/collector-management-permissions`  
**Status:** Phase 1 DDL review draft prepared; not applied.  
**Production impact:** None. No live schema, RLS policy, Auth account, Edge Function, data row, or deployment was changed.

## Why the company layer is required

FawziNet is the first ISP tenant, not a shared global owner of all ISP customer data. Each ISP must own its subscribers, services, invoices, payments, receipts, collectors, expenses, collection wallet, WhatsApp settings, Wish Money payment number, message logs, and templates. Platform administration is separate from company membership.

An ordinary login belongs to one active ISP company only. A company admin manages only that ISP. Collectors and optional collector supervisors stay inside the same company. A platform Super Admin has no ambient access to tenant records: cross-company support requires a short-lived session for one selected company, a reason, a visible tenant context, and audit events.

## Phase 1 database objects drafted

The review SQL file is `supabase/review/company_tenancy_phase1.sql`. It is additive and intentionally outside the automatic migration directory.

| Object | Purpose |
|---|---|
| `private.companies` | ISP tenant identity and active/suspended state |
| `private.company_memberships` | Auth user → one ISP company; company_admin / collector / collector_supervisor |
| `private.company_settings` | Company Wish Money number, WhatsApp sender/instance, Vault secret reference, templates |
| `private.platform_roles` | Explicit platform Super Admin role, separate from ISP membership |
| `private.platform_support_sessions` | One-company support access, reason required, maximum one hour |
| `private.tenant_audit_events` | Append-only audit records |
| `private.current_company_id()` | Server-derived active company from Auth membership |
| `private.can_access_company(uuid)` | Company membership or active explicit support session |
| `private.has_company_role(uuid,text[])` | Company role check |
| `private.has_collector_permission(uuid,text)` | Seven-key allowlist, default deny |
| `company_id` nullable columns | Added in draft to all 11 currently inventoried public business tables |

Core authorization tables live in a non-exposed `private` schema. The SQL revokes direct table access from browser roles; helper functions are fixed-search-path SECURITY DEFINER functions with explicit execute grants. No user-editable Auth metadata is used for authorization.

## The seven collector capabilities

All seven keys are preserved exactly and default to false:

1. `view_only_due_invoices`
2. `view_dashboard_values`
3. `can_create_invoice`
4. `allow_partial_collect`
5. `can_create_invoice_with_auto_renew`
6. `can_view_transactions_mobile`
7. `is_super_collector`

Unknown keys and non-boolean values are rejected by the membership constraint. `is_super_collector` does not grant platform access or an unspecified supervisor action. Until the supervisor action allowlist is explicitly approved, it grants no extra action.

## Live inventory reviewed on 2026-12-28 (read-only)

- 11 public business tables were found; RLS is enabled on all 11, but existing policies are FawziNet-specific, not tenant membership policies.
- Existing `is_fawzinet_admin()` uses a fixed Auth UUID + email check. This is not a multi-tenant role model and must be replaced only in a tested cutover.
- Existing collector payment and wallet SECURITY DEFINER functions rely on the current collector/admin model; they need tenant-scoped rewrites and grant review before use by multiple ISPs.
- Two Edge Functions are deployed: `create-collector` and `send-whatsapp`. The repository version of collector provisioning intentionally fails closed; the live function must not be replaced until tenant authorization is ready.
- No Storage buckets or Storage policies were found. The inspected non-system views were extension/Vault views only.
- Security Advisor currently reports the mutable search_path warning on `prevent_delete_linked_collector()`, six authenticated-callable SECURITY DEFINER warnings, and leaked-password protection disabled. The performance advisor reports 11 unindexed foreign keys plus RLS/permissive-policy findings. These findings are recorded for the security cutover; this phase does not modify them.
- The SQL Editor inventory query for `cron.job` returned “relation does not exist”; therefore scheduled jobs were not confirmed through that view and must be checked through the platform UI/API before final cutover.

## What Phase 1 does — and does not do

The draft creates the company model, membership/role records, company settings, support-session and audit structures, server-side resolver helpers, and nullable company ownership columns. It deliberately leaves current business-table policies and all existing rows unchanged.

**It does not yet isolate tenant data.** Nullable `company_id` values remain empty until a reviewed backfill. No company RLS policies are installed. No collector account creation is enabled. No existing payments, receipts, invoices, users, or company records are modified.

## Required next phases

### Phase 2 — FawziNet bootstrap and backfill (development only first)

- Create the FawziNet company and map the verified existing FawziNet administrator account to `company_admin`.
- Map the existing collector Auth user to that company and preserve the existing collector record.
- Backfill `company_id` parent-first: services, collectors, customers, then customer_services/invoices, then invoice_items/payments/receipts/wallet transactions/WhatsApp logs/expenses.
- Confirm every row has exactly one company and no mismatched relationship before adding NOT NULL and composite constraints.

### Phase 3 — integrity and enforcement

- Add unique `(company_id,id)` keys on referenced parents.
- Add and validate composite foreign keys for customer, service, collector, invoice, payment, receipt, and wallet relationships.
- Replace legacy FawziNet-wide RLS policies with explicit company-scoped policies and collector assignment/capability checks.
- Review table grants separately from RLS. Test direct REST reads/writes and RPC calls using two ISP companies, including guessed UUIDs.
- Refactor every browser query and Edge Function to derive tenant context server-side. Client-provided company IDs are filters only, never authority.

### Phase 4 — company operations and platform administration

- Add safe company provisioning and company-admin invitation flows.
- Enable company-specific Wish Money number and WhatsApp sender/provider configuration. Provider secrets must remain in Vault/Edge Function secrets, never browser-readable settings.
- Add platform Super Admin support entry/exit with one-hour expiry, required reason, visible company banner, and append-only audit.
- Only then enable collector provisioning, seven permission controls, and optional company-scoped supervisor role.

## Required release gates

- Two-company positive and negative tests for every table, RPC, Edge Function, and relationship.
- Inactive company, membership, collector, and expired support session all deny access immediately.
- Cross-company foreign-key references fail even when both IDs are valid.
- Partial payment denied when `allow_partial_collect=false`; concurrency cannot over-collect.
- WhatsApp sender, Wish Money phone, templates, and delivery logs never cross company boundaries.
- Existing FawziNet invoices, payments, generated invoice totals, receipt printing, and collection wallet reconcile unchanged.
- Backup and rollback plan approved before any production schema change.

## Current safe status

The SQL is a review draft, not a live migration. Do not merge the feature branch or deploy production until Phases 2–4 and the release gates pass in a disposable development database.

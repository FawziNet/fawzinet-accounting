# ISPInvoices multi-tenant data model — design draft

**Status:** Design only; not an executable migration.  
**Target branch:** `feature/collector-management-permissions`  
**Production impact:** None. No Supabase SQL, data, Auth users, deployments, or production branch are changed by this document.

## 1. Product and tenancy boundaries

- **ISPInvoices** is the customer-facing SaaS product.
- **FawziNet** is the platform owner and also the first ordinary ISP tenant/company.
- Every ISP company (including FawziNet) owns its own subscribers, service catalog, invoices, payments, collectors, expenses, receipts, WhatsApp configuration, message logs, and operational settings.
- Platform ownership does not automatically grant access to tenant business data. Platform support access must be explicit, time-limited, reason-recorded, and audited.
- Tenant identity is resolved from the authenticated user's active membership on the server/database. A client-provided `company_id` is never trusted as authorization.

## 2. Core identity tables

### `companies` (new)
Suggested fields:
- `id uuid primary key`
- `name text not null`
- `slug text unique not null`
- `status text not null` (e.g. active, suspended)
- `created_at`, `updated_at`

FawziNet receives one company row during the reviewed backfill. It is not a special shared-data tenant.

### `company_memberships` (new)
Suggested fields:
- `id uuid primary key`
- `company_id uuid not null references companies(id)`
- `user_id uuid not null references auth.users(id)`
- `role text not null` (initially `company_admin` or `collector`)
- `is_active boolean not null default true`
- `created_at`, `updated_at`
- Unique membership per `(company_id, user_id)`; index active memberships by `user_id` and `company_id`.

**Account model decision: separate company accounts.** Each employee login belongs to exactly one ISP company; do not offer cross-company membership or a company switcher for ordinary users. Enforce one active company membership per Auth user with a database constraint/transaction-safe creation flow. A collector's operational permissions are scoped to that company's membership and collector record, not to global user metadata. If a person works for another ISP, create a separate login for that company.

### Platform administration (separate from tenant membership)
Use a separate platform-role table or tightly controlled role assignment for platform operators. Do not infer platform Super Admin from being a company admin, from email domains, from user metadata, or from a client-supplied flag. **Platform access decision: the FawziNet platform Super Admin may enter and administer any tenant when needed.** Implement this as an explicit privileged support/admin session, not as ordinary tenant membership. Require authenticated platform role, selected company, recorded reason, session start/end, and immutable audit events for reads and writes (operator, company, action, target record, timestamp, and outcome). Make the active tenant context visible in the UI, provide an explicit exit action, and prevent accidental cross-tenant operations. Platform access is broad by authorization, but must remain attributable and auditable.

## 3. Tenant ownership map from the live schema supplied for this review

All listed business tables are tenant-owned. Add `company_id uuid` to each during a staged migration, backfill, validation, then enforce NOT NULL.

| Existing table | Tenant ownership and relationship rules |
|---|---|
| `collectors` | Owned by one company. Collector login/membership must resolve to this same company. |
| `collector_wallet_transactions` | Same company as its collector and optional payment. |
| `customers` | Owned by one company; optional assigned collector must belong to that company. |
| `customer_services` | Same company as customer and service. |
| `services` | Company-specific catalog; same service name may exist in different companies. |
| `invoices` | Same company as customer; invoice number unique within company, not globally. |
| `invoice_items` | Same company as parent invoice. |
| `payments` | Same company as parent invoice and optional collector. Receipt number unique within company. |
| `receipts` | Same company as customer and invoice. |
| `expenses` | Owned by one company. |
| `whatsapp_broadcast_logs` | Owned by one company; record the initiating user and customer only within that company. |

This is the inventory of the 11 public tables supplied in the read-only Supabase results. Reconfirm against a full schema export before migration; additional tables, views, policies, functions, storage objects, and Auth hooks may exist outside this inventory.

## 4. Referential integrity — mandatory composite constraints

A simple `company_id` column is insufficient. Every tenant-owned parent that is referenced by another tenant-owned row must expose a unique key on `(company_id, id)`. Child references then use composite foreign keys, for example:

- `invoices(company_id, customer_id) -> customers(company_id, id)`
- `customer_services(company_id, customer_id) -> customers(company_id, id)`
- `customer_services(company_id, service_id) -> services(company_id, id)`
- `invoice_items(company_id, invoice_id) -> invoices(company_id, id)`
- `payments(company_id, invoice_id) -> invoices(company_id, id)`
- `payments(company_id, collector_id) -> collectors(company_id, id)` (nullable collector handled consistently)
- `receipts(company_id, customer_id) -> customers(company_id, id)`
- `receipts(company_id, invoice_id) -> invoices(company_id, id)`
- `collector_wallet_transactions(company_id, collector_id) -> collectors(company_id, id)`
- `collector_wallet_transactions(company_id, payment_id) -> payments(company_id, id)`
- `customers(company_id, collector_id) -> collectors(company_id, id)`

Use company-scoped unique constraints for `(company_id, invoice_number)`, `(company_id, receipt_number)`, and `(company_id, service name)`. Preserve globally unique Auth identity/email constraints where Supabase Auth requires global uniqueness. Decide collector login cardinality before changing the existing global unique constraints on `auth_user_id` and `login_email`.

## 5. Authorization model

- A single database helper resolves the caller's company from the authenticated user's one active company membership. It must reject missing or inactive membership; never trust a client-provided `company_id`.
- Platform Super Admin is resolved separately from a protected platform-role record. When acting inside a tenant, require an explicit support/admin session bound to exactly one company and write immutable audit events. Platform authority must not be copied into tenant memberships.
- Company admins: full business administration within their company only.
- Collectors: only assigned customer/invoice/payment/wallet records within their company, subject to server-enforced permission checks.
- Inactive membership or inactive collector: deny tenant access at RLS and Edge Function boundaries; hiding UI controls is not authorization.
- All tenant tables get explicit RLS policies for SELECT/INSERT/UPDATE/DELETE as required. Review grants separately; RLS does not neutralize table privileges such as TRUNCATE or bypass behavior of privileged roles.
- Keep `is_super_collector` scoped to one company. It must never confer platform-wide access.
- Edge Functions using service role must authenticate the caller, resolve membership and role from trusted database rows, enforce each operation's permission, validate every referenced row belongs to that company, and write audit events for sensitive changes.
- Do not use the current fixed FawziNet UUID allowlist as the multi-tenant authorization model.

## 6. Existing trigger/function changes required

- `prevent_delete_linked_collector`: preserve the safety behavior, but ensure company-scoped collector lifecycle and membership deactivation are handled consistently.
- `set_updated_at`: can remain generic.
- `update_invoice_payment`: preserve recalculation for INSERT/UPDATE/DELETE, including both old and new invoices when a payment moves. It must only recalculate invoices referenced through same-company composite foreign keys. Add tests for payment reassignment and deletion. Consider locking/transaction concurrency so simultaneous payments cannot produce stale totals.
- Audit all SECURITY DEFINER functions for fixed `search_path`, narrow EXECUTE grants, and explicit tenant authorization.

## 7. Collector permissions

**Decision: retain the intent of the existing seven settings for backward compatibility, but formalize their meaning and enforce them server-side.** Treat them as company-scoped capabilities, default-deny when absent, and validate them in RLS/database functions or authenticated Edge Functions for every relevant operation:
- `view_only_due_invoices`: collector invoice/customer lists are restricted to invoices currently due or outstanding; it never grants access to another customer's records.
- `view_dashboard_values`: permits dashboard financial totals/aggregates; without it, hide and deny access to those values at the data/API layer.
- `can_create_invoice`: permits invoice creation only for customers the collector is authorized to manage in the same company.
- `allow_partial_collect`: permits recording a payment smaller than the outstanding balance; otherwise require full settlement or reject the partial amount server-side.
- `can_create_invoice_with_auto_renew`: permits the specific auto-renew invoice workflow; it does not grant general renewal or pricing authority.
- `can_view_transactions_mobile`: permits viewing the collector's allowed transaction history in the mobile experience; scope rows to that collector and company.
- `is_super_collector`: treat this as a company-scoped elevated collector role/capability, not a platform role. It may grant only explicitly enumerated supervisor actions within its own company and must never bypass tenant isolation or platform audit requirements.

The UI may display/edit these settings, but client-side JSONB checks alone are not security controls. Store permissions in a validated, typed/allowlisted structure; reject unknown keys; enforce default-deny on missing values; and test both allowed and denied cases for every capability. Company admins manage their company's collector permissions. Only platform Super Admin may perform cross-company support access.

## 8. WhatsApp isolation

WhatsApp provider connection details, sender phone number, templates, opt-out settings, and delivery logs belong to a company. The FawziNet sender must not be reused for another ISP. Logs should contain `company_id`, `customer_id` (nullable), `initiated_by`, provider message ID, status, and timestamps. Authorization and send operations must resolve the company's configured connection server-side.

### Company-specific Wish Money payment number

- When creating or editing an ISP company (for example, IssaNet), the company setup flow must collect its **Wish Money payment phone number** as a company-level setting.
- This number is inserted automatically into that company's approved payment reminders, due-payment notices, and payment-instruction templates sent to its subscribers.
- Resolve the number server-side from the subscriber's owning company. Never trust a number supplied by the browser as the authoritative template value.
- FawziNet subscribers see the FawziNet Wish Money number; IssaNet subscribers see the IssaNet Wish Money number. A company must never inherit or display another company's payment number.
- Keep this field separate from the WhatsApp sender/provider number and credentials. The sender identifies which WhatsApp account sends the message; the Wish Money number tells the customer where to pay. They are distinct settings and may differ.
- Store it in the company profile/settings (for example, `companies.wish_money_phone` or an equivalently named validated field), normalize it to an international phone format, and audit changes.
- Approved templates use a server-resolved placeholder such as `{wish_money_phone}`. Verify the rendered message per tenant before enabling sends.

## 9. Safe migration phases — not yet executable

1. Freeze a complete schema/RLS/grants/functions/triggers inventory and identify all app query paths.
2. Create `companies` and `company_memberships` in a development database only; define the platform-role/support-audit model.
3. Insert the FawziNet company and map all existing rows to it in a reviewed, transactionally safe backfill. No production IDs or secrets in source control.
4. Add nullable `company_id` columns and indexes; backfill parent-to-child in dependency order.
5. Add composite unique constraints and foreign keys as NOT VALID where supported, validate them, and check for orphan/mismatched rows.
6. Implement membership-based helper functions and tenant RLS; test with real non-owner test accounts from at least two companies.
7. Refactor all browser queries and Edge Functions to derive tenant context server-side.
8. Verify the seven collector permissions, inactive-user denial, cross-company reads/writes, foreign-key isolation, WhatsApp separation, and payment trigger behavior.
9. Only after passing tests, enforce NOT NULL and prepare a separate production rollout with backup, rollback, and explicit approval.

## 10. Required acceptance tests

- Company A cannot SELECT, INSERT, UPDATE, or DELETE Company B records.
- Company A cannot reference Company B customer, service, invoice, payment, collector, receipt, or wallet rows, even by guessing UUIDs.
- A collector cannot see unassigned customers or fully paid invoices unless explicitly permitted by the agreed policy.
- Deactivated collector or membership immediately loses access through direct API calls, not just the UI.
- Every one of the seven permissions is tested as allowed and denied.
- A payment insert/update/delete recalculates only the correct same-company invoice(s); moving a payment recalculates both old and new invoices.
- A platform operator cannot view tenant financial data without an explicit audited support session.
- WhatsApp sender credentials, templates, logs, and phone numbers never cross company boundaries.

## 11. Decisions recorded and remaining verification

Resolved from the product owner:
1. Each company has separate logins; an ordinary user account belongs to exactly one ISP company.
2. FawziNet platform Super Admin can enter any company when needed through an explicit, visible, audited support/admin session.
3. Preserve the intent of the seven existing collector settings, formalize the behaviors above, and enforce them server-side with default-deny. `is_super_collector` is company-scoped and is not a platform privilege.

Implementation recommendation for receipts/payments: treat `payments` as the authoritative financial event. A receipt is a document generated from a payment; if persistent receipt rows are needed, link each receipt to its source payment with `payment_id` and prevent duplicate receipt creation. Do not maintain a second independent amount/method ledger. The current browser payment flow inserts into `payments` and renders/prints/WhatsApps a receipt, but the reviewed save path does not insert into `receipts`. Preserve existing historical `receipts` rows until they are inspected and reconciled; do not backfill, delete, or rewrite them blindly.

Still required before executable migrations:
1. Inspect existing `receipts` rows and relationships (counts, orphan links, amount/method/date mismatches) before deciding how to preserve historical data or introduce `payment_id`.
2. Are there any additional public/private schemas, views, Storage buckets/policies, scheduled jobs, Auth hooks, or deployed Edge Functions that own tenant data? Complete the inventory before changing schema or policies.
3. Confirm the final permission matrix against actual app workflows and test accounts, especially what supervisor actions `is_super_collector` should allow.

**No SQL migration should be generated or applied until the complete schema inventory, receipt lifecycle, and permission tests are reviewed. No production change is authorized by this design update.**

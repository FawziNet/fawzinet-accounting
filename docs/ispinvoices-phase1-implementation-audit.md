# ISPInvoices implementation audit — phase 1

**Branch:** `feature/collector-management-permissions`  
**Audit type:** Read-only source review.  
**Production / Supabase impact:** None. No SQL was executed, no Supabase data or settings were changed, and no deployment or merge was performed.

## Confirmed application structure

The current app is a single-page `index.html` application using the Supabase JavaScript client directly from the browser. Its data loader reads these tables directly: `customers`, `customer_services`, `services`, `collectors`, `invoices`, `payments`, `expenses`, and `whatsapp_broadcast_logs`. The browser currently has no explicit tenant context or `company_id` filter in the reviewed data-loading path.

The app also performs direct browser-side writes to customer, customer-service, collector, service, invoice, payment, and expense tables. Multi-tenant security therefore cannot be achieved by changing navigation or adding a company selector alone; every table policy, relationship, write path, and privileged function must be tenant-aware.

## Critical findings

### 1. Existing collector SQL is unsafe as a multi-tenant baseline

- `supabase/collectors.sql` creates a permissive authenticated policy with `USING (true)` and `WITH CHECK (true)`. This is not acceptable for tenant data.
- `supabase/collector_permissions.sql` uses a hard-coded list of FawziNet user UUIDs as its admin model. This is not a scalable platform-role or company-membership model.
- The permissions column only checks that the JSON value is an object; it does not validate the seven supported keys or enforce them server-side.

**Action:** Treat these SQL files as legacy FawziNet-only scripts. Do not run them as ISPInvoices tenant migrations. Replace them only after the final migration has been designed and tested.

### 2. Collector provisioning Edge Function is single-tenant

`supabase/functions/create-collector/index.ts`:
- Uses a hard-coded FawziNet UUID allowlist.
- Selects a collector by ID without validating a company boundary.
- Creates Auth users with client-supplied collector IDs and stores role hints in user metadata.
- Does not create or validate a company membership.
- Does not write platform or company audit events.

It must be redesigned to resolve the caller's platform role or company-admin membership from trusted database records, validate the collector belongs to that same company, create the user and membership transactionally (or with reliable compensating cleanup), and record the operation.

### 3. WhatsApp sender is hard-wired to FawziNet

`supabase/functions/send-whatsapp/index.ts`:
- Contains a hard-coded provider instance ID and one FawziNet admin UUID.
- Has no company resolution, tenant-scoped WhatsApp configuration, collector permission check, or tenant audit record.
- Allows wildcard CORS; this is not an authorization boundary, but should be narrowed to the deployed app origins during the secure refactor.

Provider credentials and sender instances must be selected server-side from the active company's configuration. FawziNet's sender must never be reused for another ISP.

### 4. Payment and receipt lifecycle

The browser payment flow inserts a row into `payments`, then renders/prints a receipt and attempts WhatsApp delivery. In the reviewed payment-save path, it does not insert a corresponding row into `receipts`. The `receipts` table is queried by duplicate-check and reset/cleanup tools, but the actual payment flow treats `payments` as the transaction record.

**Recommended data model:** `payments` is the authoritative financial event. A receipt is a presentation/document generated from that payment (and should carry a `payment_id` if persistent receipt records are required). Do not maintain a second independent amount/method ledger in `receipts`. Before adding a `payment_id` constraint or backfilling, inspect existing receipt rows and confirm whether historical records need to be preserved. Until then, keep `receipts` as a legacy compatibility table and do not auto-delete or rewrite its data.

### 5. Payment totals have more than one writer

The app inserts a payment, then also updates `invoices.amount_paid/status` in browser code. The existing database trigger `update_invoice_payment()` already recalculates invoice totals from the payments table. The browser-side update is redundant and creates a competing write path. The refactor should make the database transaction/trigger the sole authority for `amount_paid` and `status`, with concurrency tests for simultaneous collections and payment reassignment.

### 6. Existing UI/data access is not tenant-scoped

The current app's `loadAll()` reads all rows from the listed operational tables and caches them in the browser. There is no tenant identifier in the reviewed queries. RLS must enforce tenant isolation independently of client filters, then the app should query only the authenticated user's company context. Do not rely on browser-provided `company_id` as proof of access.

## Safe implementation order

1. Finish the database inventory (all schemas, tables, views, materialized views, policies, grants, functions, triggers, Storage buckets/policies, Auth hooks, and deployed Edge Functions).
2. Snapshot counts and relationships for existing receipt rows; confirm no orphan or cross-customer/invoice mismatches.
3. Build the identity and tenant schema in a separate development Supabase project first.
4. Implement server-derived company identity, platform-role checks, explicit audited support sessions, and composite tenant foreign keys.
5. Add tenant RLS and verify with two separate company logins plus a platform Super Admin account.
6. Refactor collector provisioning, payment handling, and WhatsApp functions to company scope.
7. Refactor the browser app only after server-side tenant policies are in place and testable.
8. Run negative tests for cross-company reads/writes and all seven collector permissions.
9. Prepare a separate production migration, backup, rollback plan, and rollout checklist. Production changes require explicit approval.

## Follow-up billing and receipt source review — 2026-12-28

A second read of the current feature-branch payment flow confirms:

- The payment form limits the amount to a positive value no greater than the outstanding balance calculated from the browser cache.
- A payment is inserted into `payments`; the UI does not create a second row in `receipts`.
- The invoice payment trigger remains the intended authority for `invoices.amount_paid` and `status`; the browser does not write those fields.
- After the payment insert succeeds, the app reloads its data and opens a receipt view with a print action. WhatsApp remains a separate user-initiated action.
- Invoice creation removes the generated `total` field from the insert payload and supplies the source subtotal/discount/fee fields instead.

### Remaining billing risks — not yet fixed

1. The outstanding-balance validation is browser-side and uses cached invoice values. Two simultaneous collectors, or a stale browser session, could both pass the check. A server/database-side transaction guard must prevent over-collection and be tested under concurrent inserts before enabling multi-user collection.
2. Receipt references are currently generated from the last eight digits of `Date.now()`. This is not a robust uniqueness strategy for simultaneous payment inserts. Introduce a database-generated, company-scoped unique receipt number in the reviewed billing migration.
3. The payment form's displayed receipt is generated from the payment row and invoice cache; the legacy `receipts` table remains unused by this flow. Preserve it until historical rows and relationships are fully reconciled.
4. These checks establish source-code behavior only. They do not prove that live triggers, grants, RLS, or concurrent payment behavior are correct.

The feature-branch guard script now contains static assertions for positive/within-balance payment validation, payment-table insertion, receipt display, no duplicate receipt-ledger insert, and omission of generated `invoices.total`. CI execution for the latest commit has not yet been confirmed.

## Not done in this phase

- No migration file intended for execution has been created.
- No SQL has been run against Supabase.
- No data has been changed or deleted.
- No Auth user, Edge Function deployment, Vercel deployment, branch merge, or production change has occurred.


## Company contact and Wish Money number — confirmed requirement

During company creation/editing, collect the company's own Wish Money payment phone number. Store it on the company profile (recommended `companies.wish_money_phone`) and resolve it server-side when rendering approved payment/reminder templates. IssaNet customers must see IssaNet's number; FawziNet customers must see FawziNet's number. This is distinct from the WhatsApp sender/provider account and credentials. Never fall back to another company's number. Normalize and validate the number and audit changes.


## Next required database evidence

A SELECT-only inventory script is now available at `docs/supabase-readonly-inventory.sql`. It collects schemas/relations, columns, constraints, indexes, RLS policies, grants, triggers, routine metadata, Storage bucket/policy metadata, and payment/receipt counts and relationship checks. It does not read secrets or modify data.

The live database inventory cannot be completed from repository access alone. Run the script in the Supabase SQL Editor against the intended development Supabase project and provide the result sets before any executable tenant migration is written. If the Storage section errors because the Storage schema is unavailable, report that separately; do not replace it with assumptions.

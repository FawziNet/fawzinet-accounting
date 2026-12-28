# Zero-cost development and authorization test plan

**Branch:** `feature/collector-management-permissions`  
**Status:** Planning and test specification only.  
**Production impact:** None.  
**Cost rule:** No paid Supabase branches, projects, add-ons, or upgrades. No billing confirmation will be requested.

## 1. Why no hosted Supabase branch was created

The current Supabase project has no development branches. Supabase's branch-creation tool explicitly warns that branches can incur hourly compute and usage charges. The owner has required a free-only workflow, so this route is not being used.

The current repository also has no checked-in local Supabase CLI configuration at `supabase/config.toml`, and no isolated database is currently connected. Do not run test migrations or destructive test fixtures against the live project.

Preferred zero-cost path: use a local PostgreSQL/Supabase development stack on the owner's computer only if Docker/Supabase CLI can be installed without charge and the owner is comfortable with that setup. Until then, continue with static code review, read-only live metadata inspection, and test specifications in Git. Never use the production database as a test database.

## 2. Confirmed live facts that tests must cover

- 11 public business tables, each with RLS enabled but not FORCE RLS.
- 17 public RLS policies; policies are single-tenant FawziNet rules.
- 9 public routines, including 6 SECURITY DEFINER routines executable by authenticated users.
- `collector_record_payment()` currently does not enforce `allow_partial_collect`.
- `collector_can_view_customer()` does not consult a typed/validated permission model.
- Current collector authorization helpers use a fixed FawziNet administrator identity; not suitable for ISPInvoices tenant membership.
- No Supabase development branch exists.
- No Storage buckets/policies, Auth triggers, or pg_cron extension were found in the cross-schema catalog pass.

## 3. Required test fixtures — synthetic only

Create all fixtures only in an isolated local/test database:
- Company A: FawziNet test tenant.
- Company B: IssaNet test tenant.
- One company admin and two collectors per company.
- Separate Auth identities for every test user.
- Customers, services, invoices, payments, receipts, expenses, and wallet transactions with synthetic IDs and amounts.
- One inactive membership and one inactive collector.
- No production customer names, phone numbers, emails, user IDs, tokens, API keys, or payment history.

## 4. Tenant isolation acceptance matrix

| Test | Company A / user A expected result |
|---|---|
| SELECT Company B customer by guessed UUID | No row |
| SELECT Company B invoice/payment/receipt/wallet row | No row |
| INSERT customer with Company B company_id | Rejected |
| INSERT invoice referencing Company B customer | Rejected by authorization and composite FK |
| Attach Company B service to Company A customer | Rejected |
| UPDATE or DELETE Company B record | No row changed |
| Use inactive membership | Denied |
| Use inactive collector login | Denied |
| Supply a forged company_id in request body | Ignored/rejected; server derives active company |
| Platform operator without support session reads tenant data | Denied |
| Platform operator with active support session | Allowed only for selected company; action audited |
| End support session then repeat access | Denied |

## 5. Seven collector permission tests

Every permission must have both a positive and a negative test, including direct RPC/API calls that bypass the UI.

1. `view_only_due_invoices`: only outstanding/due invoices and their authorized customer details are visible.
2. `view_dashboard_values`: dashboard totals are denied at the data/API layer when false.
3. `can_create_invoice`: invoice creation denied when false, even via direct insert/RPC.
4. `allow_partial_collect`: amount below remaining balance is rejected when false; allowed when true; overpayment always rejected.
5. `can_create_invoice_with_auto_renew`: auto-renew workflow denied when false without granting general pricing/admin rights.
6. `can_view_transactions_mobile`: only the collector's own permitted transactions are visible when true; denied when false.
7. `is_super_collector`: only explicitly enumerated supervisor actions within the same company; never platform access or cross-company access.

## 6. Financial integrity tests

- Payment INSERT recalculates only the linked invoice's `amount_paid` and status.
- Payment UPDATE within one invoice recalculates that invoice.
- Payment reassignment recalculates both old and new invoices.
- Payment DELETE recalculates the old invoice.
- Concurrent collections cannot over-collect or produce stale balances.
- Partial payment keeps the customer in the partial state with exact remaining amount.
- Receipt print/WhatsApp presentation does not create duplicate financial ledger entries.
- Historical `receipts` rows remain unchanged until a separately reviewed reconciliation plan exists.

## 7. Edge Function and account lifecycle tests

- Collector provisioning requires an active company admin or authorized platform operator.
- Auth user and company membership creation are atomic or have reliable compensating cleanup.
- Email/password changes cannot affect another company's user.
- Deactivated collector/membership loses access on subsequent requests.
- Every privileged operation validates company ownership of all referenced IDs.
- Every sensitive platform support action records operator, tenant, reason, target, timestamp, and outcome.

## 8. WhatsApp tenant boundary tests (later phase)

- FawziNet uses only FawziNet's provider connection and Wish Money number.
- IssaNet uses only IssaNet's provider connection and Wish Money number.
- No fallback to another company's number or provider credentials.
- Delivery logs are tenant-scoped.
- These tests are separate from the currently deferred FawziNet delivery-error investigation.

## 9. Exit criteria before any production approval

- All tests above pass in an isolated environment with two company accounts.
- Security Advisor warnings are triaged and each intentional SECURITY DEFINER function has least-privilege EXECUTE grants and a fixed safe search_path.
- The seven permissions are enforced server-side.
- RLS, composite foreign keys, unique constraints, and tenant-scoped RPC/Edge Functions are verified.
- Backup, rollback, deployment sequence, and post-deploy verification are documented.
- Owner explicitly approves the production migration and deployment as a separate decision.

**Current status:** No migration is ready to execute. The next design blocker is the exact allowed action list for `is_super_collector`; the test plan deliberately does not invent those supervisor privileges.

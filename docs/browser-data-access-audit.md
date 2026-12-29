# Browser data-access audit — collector and billing work

**Reviewed branch:** `feature/collector-management-permissions`  
**Source:** `index.html` at commit `b6fd966337c4693728f1a4c35be85c28136ed83c`  
**Review type:** Static source inspection; no database or production changes.

## Confirmed browser access surface

The current single-page app uses the Supabase JavaScript client directly in the browser. A source scan found direct table references to:

| Table | Direct references | Observed operations / purpose |
|---|---:|---|
| `collectors` | 6 | List/read, create, update permissions/details, deactivate, delete |
| `customers` | 8 | Create, update, deactivate/reactivate, delete, bulk import and duplicate handling |
| `customer_services` | 13 | Read, insert, update/delete service links, subscriber/service price lookups |
| `services` | 2 | Create/update and delete service catalog entries |
| `invoices` | 6 | Read, create, delete duplicate/last subscription charges |
| `invoice_items` | 4 | Read/check and delete invoice detail rows during guarded cleanup |
| `payments` | 2 | Read/check payment links; payment writes use a dynamic table selector in the shared modal save handler |
| `receipts` | 3 | Read/check historical receipt links; no receipt insert was found in the inspected source |
| `whatsapp_broadcast_logs` | 1 | Insert WhatsApp delivery/broadcast log records |

The app also calls the `reset_subscription_billing` RPC. Authentication calls found in the source are `getSession`, `signInWithPassword`, and `signOut`.

**Important scan detail:** the shared modal save handler selects a table dynamically for some record types, so the literal-reference counts above are not a complete count of every runtime request. This source scan did not find a literal `db.from('expenses')` reference in the inspected `index.html`; verify the live app's expense workflow before treating expenses as covered by this browser map.

## Tenant-isolation findings

1. No `company_id` reference was found anywhere in the current `index.html` source.
2. The browser data model therefore has no explicit tenant context in the reviewed source. UI filters or client-side row filtering cannot provide tenant security.
3. Multiple tables are read directly into the browser and mutated directly from it. Each table needs database-enforced company ownership and operation-specific RLS; every referenced parent/child row must be proven to belong to the same company.
4. Collector permission switches are updated directly on the `collectors` table from the browser. Until server/database policies enforce each permission, these switches are presentation/settings only and must not be treated as authorization.
5. Collector creation UI remains present in the browser. The current `create-collector` Edge Function intentionally returns HTTP 503 until tenant authorization exists; do not interpret the visible form as proof that secure account provisioning is available.
6. The browser calls `reset_subscription_billing` through RPC. Before tenant rollout, this function must be inspected for owner, SECURITY DEFINER status, fixed search path, execute grants, company scoping, and safeguards against deleting another tenant's financial records.

## Required implementation sequence

- Freeze the complete live schema, policies, grants, constraints, triggers, function definitions, Storage policies/buckets, Auth hooks, and deployed Edge Function inventory.
- Build and test trusted company membership and tenant resolution before adding client-side tenant filters.
- Add company ownership and composite foreign keys to every tenant-owned row, including records reached through dynamic table writes.
- Replace unrestricted browser writes with narrowly authorized database functions/Edge Functions where atomicity or elevated privileges are required.
- Enforce all seven collector permissions server-side, default-deny, including direct API/RPC attempts.
- Review every cleanup, bulk-import, archive, delete, WhatsApp, invoice, and payment path for company scope and audit requirements.
- Test with two distinct ISP accounts, including guessed foreign UUIDs, inactive users, direct REST calls, RPC calls, and concurrent payment attempts.

## Safety status

This audit is documentation only. It does not create or apply SQL, change Supabase data, modify Auth users, deploy Edge Functions, merge the pull request, or deploy production. Keep PR #7 in Draft until the tenant database model and end-to-end security tests are complete.

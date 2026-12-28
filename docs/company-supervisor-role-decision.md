# Company-scoped collector supervisor — product decision

**Decision date:** 2026-12-28  
**Status:** Product owner approved the role and its read-only monitoring scope.  
**Branch:** `feature/collector-management-permissions`  
**Production impact:** None. Documentation only; no database, Auth, Edge Function, deployment, or production changes.

## Approved role model

Every ISP company may appoint one or more of its own collectors as a **company-scoped collector supervisor**. This applies independently to FawziNet, IssaNet, and every future ISP tenant.

The supervisor:
- Is still a collector account and belongs to exactly one ISP company.
- May receive explicitly approved supervisory capabilities only within that same company.
- Must never view or manage another company's subscribers, collectors, invoices, payments, wallet, settings, or WhatsApp configuration.
- Is not a company administrator and is not a platform Super Admin.
- Cannot enter platform administration or cross-tenant support mode by virtue of this role.
- Can be demoted or deactivated by the company's authorized administrator; access must be revoked server-side immediately.

## Security implementation requirements

- Model supervisor status as a tenant-scoped role/capability tied to an active company membership and collector record.
- Derive company identity from trusted server/database membership; ignore client-supplied company IDs for authorization.
- Enforce every supervisor action in database RPC/Edge Function/RLS boundaries, not only in the browser UI.
- Default-deny: until an action is explicitly listed and implemented, supervisor status grants no additional action.
- Audit sensitive supervisor actions with actor, company, action, target, timestamp, and outcome.
- Add positive and negative tests proving that a supervisor in Company A cannot access Company B, including guessed record IDs and direct RPC/API calls.

## Approved supervisor capabilities

When the membership role is `collector_supervisor` and the independent `is_super_collector` switch is ON, the supervisor may view the other collectors in that same ISP company and monitor their collection/payment and wallet activity. This is read-only.

The supervisor may not create, edit, deactivate, or reassign collectors; reassign subscribers; settle wallets or approve adjustments; change permissions, pricing, services, company settings, or WhatsApp settings; or access another company or platform administration. These restrictions must be enforced server-side.

## Delivery boundary

This decision updates product requirements only. The existing Draft PR remains unmerged, the production `main` branch remains unchanged, and no live Supabase changes are authorized by this document.

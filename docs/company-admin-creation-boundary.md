# Company administrator creation boundary

**Decision:** Approved product rule — 2026-12-28  
**Branch:** `feature/collector-management-permissions`  
**Production impact:** Documentation only; no live Auth, database, or deployment changes.

## Non-negotiable role boundary

The FawziNet company administrator account created/assigned by the platform owner is a **company administrator**, not a platform administrator.

That company administrator:
- Can create, edit, and deactivate **Collector** and optional **Collector Supervisor** accounts belonging to FawziNet, with the seven approved independent switches.
- Cannot create another Admin account.
- Cannot invite, promote, or change any user into `company_admin`, `platform_super_admin`, or any other administrator role.
- Cannot create another ISP company or grant access to another ISP.
- Cannot access platform administration or cross-company support tools.

Only the platform owner / explicitly authorized **Platform Super Admin** may create an ISP company and assign its initial company administrator. Platform Super Admin status must be stored in the separate platform-role model, never inferred from a company-admin role or browser-provided data.

## Enforcement requirements

1. Company-admin collector creation may accept only `collector` or the optional company-scoped `collector_supervisor` role. It must reject `company_admin`, `platform_super_admin`, and every other role, even if a caller bypasses the UI. The server rejects any role escalation field.
2. Company admins cannot call membership-invite, role-change, platform-user, or company-creation operations.
3. The Edge Function derives the company ID from the authenticated caller's active membership and checks that the target collector belongs to that same company.
4. Only the platform-admin provisioning path may create or assign `company_admin` memberships.
5. Role changes and invitations are audited with actor, company, target, action, timestamp, and outcome.
6. Add negative tests proving a company admin cannot create a second admin, promote a collector, assign platform roles, create an ISP, or access another company's membership records.
7. UI hiding is supplementary only; authorization is enforced in database/RPC/Edge Function boundaries.

## Current release gate

Collector provisioning remains fail-closed until tenant membership and authorization are implemented and tested. This rule does not authorize any production schema change, Auth mutation, Edge Function deployment, PR merge, or production deployment.

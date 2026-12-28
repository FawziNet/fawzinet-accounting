# Collector identity and account-provisioning readiness

**Date:** 2026-12-28  
**Branch:** `feature/collector-management-permissions`  
**Live access used:** read-only SQL and source inspection only.

## Live database facts

- There is one collector row and it is active.
- Its `auth_user_id` is NULL.
- Its `login_email` is NULL/blank.
- There are three confirmed Auth users in the project.
- A read-only exact normalized email join found zero collector-to-Auth matches.
- Therefore, no existing Auth identity can be safely attributed to this collector from current database fields.

No email addresses or user IDs are reproduced in this report. Do not infer the collector identity from the number of Auth users, a display name, phone number, or assumptions about who logged in.

## Current application behavior observed on the development branch

- The collector form asks for name, phone, login email, and password for a new collector.
- Saving a new collector intentionally stops with a clear error before inserting a collector row.
- The `create-collector` Edge Function returns HTTP 503 with `TENANT_AUTHORIZATION_NOT_CONFIGURED` and creates no Auth user.
- Existing collector edits permit basic record fields only. Login email is read-only and password changes are disabled.
- The seven permission switches are display-only and disabled. The browser explicitly states that server-side enforcement is not configured.
- A collector linked to an Auth user is deactivated rather than hard-deleted. A collector with customer assignments cannot be deleted.
- These fail-closed restrictions are intentional and must not be removed before company-scoped authorization is real.

## Required safe account-linking flow

1. A company admin invokes the authenticated Edge Function; the function verifies the caller's active `company_admin` membership from the database.
2. The function derives the company ID from the caller's authenticated membership. It must ignore/reject any browser-supplied company ID as an authority source.
3. The function validates the collector record belongs to that same company and has no existing Auth link.
4. The function creates the Auth identity server-side using the service-role client, never exposing service-role credentials to the browser.
5. In one controlled transaction/RPC, it writes `collectors.auth_user_id`, normalized login email, and the matching active `company_memberships` row with role `collector`.
6. If the membership/link transaction fails after Auth creation, the function compensates by deleting the just-created Auth identity, and reports a safe failure. It must never leave an untracked active Auth user.
7. Password reset/change uses a separate authenticated server-side flow; never return a newly created password in a UI alert, log, or audit event.
8. Every collector API/RPC checks active membership, company ownership, collector status, and each permission key server-side. UI switches are not authorization.
9. Tests cover duplicate email, existing link, inactive collector, cross-company collector ID, unauthorized caller, transaction failure/compensation, and revoked membership.

## Decisions and prohibitions

- Do not auto-link the current collector to any of the three Auth users.
- Do not set `auth_user_id` or `login_email` in the live database based on guesswork.
- Do not enable the Edge Function or remove its 503 fail-closed response yet.
- Do not re-enable the legacy fixed-UUID collector SQL or any client-side service-role operation.
- Do not change live Auth users, passwords, Edge Functions, secrets, RLS, or business rows.
- Keep the current UI restrictions until this flow has been implemented and tested against two isolated companies in a disposable development database.

## Next implementation gate

The repository can safely prepare the server-side implementation and pgTAP tests as review artifacts, but cannot claim the feature works until a separate disposable Supabase/Postgres environment is available to run migrations, RLS tests, and the two-company negative-access suite.

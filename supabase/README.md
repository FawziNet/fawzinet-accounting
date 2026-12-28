# Supabase SQL and Edge Function safety

This folder contains legacy FawziNet-specific scripts. They are not safe as an ISPInvoices multi-tenant foundation.

## Disabled legacy collector scripts

- `collectors.sql` is now comment-only. Its former policy used `USING (true)` and `WITH CHECK (true)` for authenticated users.
- `collector_permissions.sql` is now comment-only. Its former authorization relied on fixed FawziNet user UUIDs rather than active company membership.
- `create-collector` now fails closed with HTTP 503 until tenant-aware authorization is implemented. It must not be redeployed in its former form.

These files were disabled on the development branch to prevent accidental execution/deployment of known unsafe authorization logic. They have not been applied to Supabase.

## Required before re-enabling collector provisioning

1. Complete live-schema/RLS/grants/functions/triggers/Storage/Edge Function inventory.
2. Implement `companies` and `company_memberships`; each ordinary user belongs to exactly one company.
3. Add tenant ownership and composite foreign keys to all company-owned rows.
4. Resolve company identity from trusted active membership on the server; never trust a browser-supplied company ID.
5. Implement default-deny RLS and server-side enforcement for all seven collector permissions.
6. Keep platform Super Admin separate from company roles; require explicit, visible, time-limited and audited support sessions.
7. Test cross-company read/write denial, inactive-account denial, and each permission's allowed/denied cases using two separate company accounts.

The WhatsApp Edge Function is still FawziNet-specific and must not be reused for another ISP. Sender credentials and Wish Money payment phone numbers must remain separate company settings.

## Billing table privilege note

`security_hardening_billing_grants.sql` revokes `TRUNCATE` and `TRIGGER` from `anon`, `authenticated`, **and `service_role`** on `invoices` and `payments`. This was applied manually to the live project and reported successful. The change does not alter payment rows or existing DML grants, but removing explicit `TRIGGER`/`TRUNCATE` privileges from `service_role` must be checked against any server-side maintenance or migration workflow that may rely on them. Do not restore these privileges blindly; verify the exact workflow and grant only what is required.

No SQL in this repository should be assumed safe to apply to production merely because it is committed to a feature branch.

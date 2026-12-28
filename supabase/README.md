# Supabase SQL safety notice

This folder contains legacy FawziNet-specific SQL scripts and integration setup files. They predate the ISPInvoices multi-tenant design.

**Do not run the existing `collectors.sql`, `collector_permissions.sql`, or `hypersender_whatsapp.sql` as an ISPInvoices multi-tenant migration.** In particular, `collectors.sql` contains an authenticated permissive policy using `USING (true)` and `WITH CHECK (true)`. The collector and WhatsApp Edge Functions are also currently FawziNet-specific.

The ISPInvoices migration must be created only after:
1. a complete live-schema/RLS/grants/functions/triggers/Storage/Edge Functions inventory;
2. a reviewed backfill and receipt/payment lifecycle;
3. tenant-aware composite foreign keys and RLS;
4. development-project tests for two companies, separate user accounts, collectors, and platform Super Admin support sessions.

No SQL in this repository should be assumed safe to apply to production merely because it is committed to a feature branch.

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../supabase/review/company_tenancy_phase1.sql", import.meta.url), "utf8");
const doc = readFileSync(new URL("../docs/company-tenancy-phase1.md", import.meta.url), "utf8");

for (const table of [
  "customers","customer_services","services","collectors","invoices",
  "invoice_items","payments","receipts","expenses",
  "collector_wallet_transactions","whatsapp_broadcast_logs"
]) {
  assert.match(sql, new RegExp("'" + table + "'"), `Missing tenant table mapping: ${table}`);
}
for (const object of [
  "create table if not exists private.companies",
  "create table if not exists private.company_memberships",
  "create table if not exists private.company_settings",
  "create table if not exists private.platform_roles",
  "create table if not exists private.platform_support_sessions",
  "create table if not exists private.tenant_audit_events",
  "create or replace function private.current_company_id()",
  "create or replace function private.can_access_company(p_company_id uuid)",
  "create or replace function private.has_company_role(p_company_id uuid, p_roles text[])",
  "create or replace function private.has_collector_permission(p_company_id uuid, p_permission text)"
]) assert.ok(sql.toLowerCase().includes(object.toLowerCase()), `Missing tenant foundation object: ${object}`);

for (const key of [
  "view_only_due_invoices","view_dashboard_values","can_create_invoice",
  "allow_partial_collect","can_create_invoice_with_auto_renew",
  "can_view_transactions_mobile","is_super_collector"
]) {
  assert.ok(sql.includes(key), `Missing allowlisted collector capability: ${key}`);
  assert.ok(doc.includes(key), `Missing documented collector capability: ${key}`);
}

assert.match(sql, /app.allow_disposable_tenant_cutover/i, "Phase 1 must fail closed outside an explicitly authorized disposable test session");
assert.match(sql, /create schema if not exists private/i);
assert.match(sql, /set search_path = ''/i);
assert.match(sql, /one_active_company_per_user/i);
assert.match(sql, /before update or delete on private\.tenant_audit_events/i);
assert.match(sql, /foreign key \(company_id\) references private\.companies\(id\) not valid/i);
assert.doesNotMatch(sql, /alter table public\.[\w]+ alter column company_id set not null/i);
assert.doesNotMatch(sql, /create policy/i, "Phase 1 must not replace live RLS policies");
assert.doesNotMatch(sql, /\bdrop\s+table\b|\btruncate\s+(?:table\s+)?public\.|\bdelete\s+from\s+public\./i);
assert.match(doc, /It does not yet isolate tenant data/);
assert.match(doc, /not a live migration/i);

console.log("Company tenancy Phase 1 review guard checks passed.");

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../supabase/review/company_tenancy_cutover.sql", import.meta.url), "utf8");
const doc = readFileSync(new URL("../docs/company-tenancy-cutover-2026-12-28.md", import.meta.url), "utf8");

for (const table of [
  "customers","customer_services","services","collectors","invoices",
  "invoice_items","payments","receipts","expenses",
  "collector_wallet_transactions","whatsapp_broadcast_logs"
]) {
  assert.match(sql, new RegExp("'" + table + "'"), `Missing tenant backfill table: ${table}`);
  assert.match(sql, new RegExp("alter table public\\." + table + " alter column company_id set not null", "i"),
    `Missing NOT NULL ownership enforcement: ${table}`);
}
for (const relationship of [
  "customers_company_collector_fk","customer_services_company_customer_fk",
  "customer_services_company_service_fk","invoices_company_customer_fk",
  "invoice_items_company_invoice_fk","payments_company_invoice_fk",
  "payments_company_collector_fk","receipts_company_customer_fk",
  "receipts_company_invoice_fk","wallet_company_collector_fk",
  "wallet_company_payment_fk","whatsapp_logs_company_customer_fk"
]) assert.ok(sql.includes(relationship), `Missing composite tenant FK: ${relationship}`);

assert.match(sql, /create unique index if not exists services_company_name_key/i);
assert.match(sql, /create unique index if not exists invoices_company_invoice_number_key/i);
assert.match(sql, /create unique index if not exists payments_company_receipt_number_key/i);
assert.match(sql, /create or replace function private\\.enforce_row_company/i);
assert.match(sql, /alter table public\\.%I force row level security/i);
assert.match(sql, /drop policy %I on %I\\.%I/i);
assert.match(sql, /private\\.platform_create_company/i);
assert.match(sql, /private\\.platform_start_support_session/i);
assert.match(sql, /private\\.platform_end_support_session/i);
assert.match(sql, /private\\.has_collector_permission\\(v_company,'allow_partial_collect'\\)/i);
assert.match(sql, /company_id=private\\.current_company_id\\(\\)/i);
assert.match(sql, /set search_path=''/i);
assert.match(sql, /f4de7792-3589-4882-a033-3791fd4d7a9d/i);
assert.match(sql, /raise exception 'Cross-company insert denied'/i);
assert.match(sql, /raise exception 'Company ownership cannot be changed'/i);
assert.match(sql, /not valid/i);
assert.match(sql, /validate constraint/i);
assert.doesNotMatch(sql, /\\b(?:truncate|delete from public\\.)\\b/i);
assert.match(doc, /not applied/i);
assert.match(doc, /create-collector/i);
assert.match(doc, /send-whatsapp/i);
assert.match(doc, /two companies/i);
console.log("Company tenancy cutover static guard checks passed.");

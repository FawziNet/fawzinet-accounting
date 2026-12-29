import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../supabase/review/company_tenancy_cutover.sql", import.meta.url), "utf8");
const doc = readFileSync(new URL("../docs/company-tenancy-cutover-2026-12-28.md", import.meta.url), "utf8");

const tables = [
  "customers","customer_services","services","collectors","invoices",
  "invoice_items","payments","receipts","expenses",
  "collector_wallet_transactions","whatsapp_broadcast_logs"
];
for (const table of tables) {
  assert.ok(sql.includes("'" + table + "'"), `Missing tenant backfill table: ${table}`);
}
assert.match(sql, /app.allow_disposable_tenant_cutover/i, "Cutover must fail closed outside an explicitly authorized disposable test session");
assert.ok(sql.includes("alter table public.%I alter column company_id set not null"), "Missing dynamic NOT NULL enforcement");
for (const relationship of [
  "customers_company_collector_fk","customer_services_company_customer_fk",
  "customer_services_company_service_fk","invoices_company_customer_fk",
  "invoice_items_company_invoice_fk","payments_company_invoice_fk",
  "payments_company_collector_fk","receipts_company_customer_fk",
  "receipts_company_invoice_fk","wallet_company_collector_fk",
  "wallet_company_payment_fk","whatsapp_logs_company_customer_fk"
]) assert.ok(sql.includes(relationship), `Missing composite tenant FK: ${relationship}`);

for (const required of [
  "services_company_name_key","invoices_company_invoice_number_key",
  "payments_company_receipt_number_key","private.enforce_row_company","private.collector_can_access_customer",
  "force row level security","private.platform_create_company",
  "private.platform_start_support_session","private.platform_end_support_session",
  "private.has_collector_permission(v_company,'allow_partial_collect')",
  "raise exception 'Cross-company insert denied'",
  "raise exception 'Company ownership cannot be changed'",
  "validate constraint","set search_path=''",
  "f4de7792-3589-4882-a033-3791fd4d7a9d"
]) assert.ok(sql.toLowerCase().includes(required.toLowerCase()), `Missing cutover invariant: ${required}`);

assert.equal(sql.includes("end $;"), false, "All PL/pgSQL blocks must use complete dollar-quote terminators");
assert.match(doc, /not applied/i);
assert.match(doc, /create-collector/i);
assert.match(doc, /send-whatsapp/i);
assert.match(doc, /two companies/i);
console.log("Company tenancy cutover static guard checks passed.");

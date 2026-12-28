import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const sql = readFileSync(new URL("../supabase/review/company_tenancy_phase2_preflight_readonly.sql", import.meta.url), "utf8");
const doc = readFileSync(new URL("../docs/company-tenancy-phase2-preflight-2026-12-28.md", import.meta.url), "utf8");

// Strip SQL comments before checking executable statements.
const executable = sql.replace(/--[^\n]*/g, "").trim();
assert.ok(executable.length > 0, "Preflight SQL must not be empty");
assert.doesNotMatch(executable, /\b(insert|update|delete|merge|truncate|drop|alter|create|grant|revoke|comment|do|call|copy)\b/i,
  "Preflight SQL must remain read-only");
assert.match(executable, /^select\b/i, "Preflight must begin with SELECT");
assert.match(executable, /information_schema\.columns/i);
assert.match(executable, /pg_constraint/i);
assert.match(executable, /auth\.users/i);
assert.match(doc, /collector identity mapping/i);
assert.match(doc, /do not guess/i);
assert.match(doc, /select-only/i);
assert.match(doc, /company isolation: not implemented or proven/i);

console.log("Company tenancy Phase 2 read-only preflight guard checks passed.");

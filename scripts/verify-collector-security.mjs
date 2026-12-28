import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const collectorsSql = read("../supabase/collectors.sql");
const permissionsSql = read("../supabase/collector_permissions.sql");
const provision = read("../supabase/functions/create-collector/index.ts");

const executableSql = /\b(?:CREATE|ALTER|DROP|GRANT|REVOKE)\s+(?:TABLE|POLICY|FUNCTION|ROLE|INDEX|TRIGGER|TYPE|SCHEMA)\b/i;
assert.equal(executableSql.test(collectorsSql), false,
  "Legacy collectors.sql must remain non-executable until tenant RLS is ready");
assert.equal(executableSql.test(permissionsSql), false,
  "Legacy collector_permissions.sql must remain non-executable until tenant RLS is ready");

assert.match(provision, /TENANT_AUTHORIZATION_NOT_CONFIGURED/,
  "Collector provisioning must fail closed before tenant authorization exists");
assert.match(provision, /},\s*503\s*\)/,
  "Collector provisioning must return HTTP 503 while tenant authorization is unavailable");
assert.doesNotMatch(provision, /f4de7792-3589-4882-a033-3791fd4d7a9d|56fd8685-73dc-434a-84ac-8897467f558c|741cff89-66fa-45b7-83a2-b37ada8b38ee/,
  "Collector provisioning must not rely on hard-coded administrator UUIDs");

console.log("Collector security guard checks passed.");

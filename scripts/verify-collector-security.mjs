import assert from "node:assert/strict";
import { readFileSync } from "node:fs";

const read = (path) => readFileSync(new URL(path, import.meta.url), "utf8");
const collectorsSql = read("../supabase/collectors.sql");
const permissionsSql = read("../supabase/collector_permissions.sql");
const searchPathHardeningSql = read("../supabase/harden_prevent_delete_linked_collector_search_path.sql");
const provision = read("../supabase/functions/create-collector/index.ts");
const createCompany = read("../supabase/functions/create-company/index.ts");
const tenancyCutover = read("../supabase/review/company_tenancy_cutover.sql");
const app = read("../index.html");
assert.doesNotMatch(app, /data-page="whatsapp-broadcast"|page\s*===\s*[\x27"]whatsapp-broadcast[\x27"]|let\s+broadcastSearch\s*=/,
  "WhatsApp Broadcast UI/module must remain removed");
assert.match(app, /archive:cache\.customers\.filter\(c=>c\.is_active===false\)\.length\}/,
  "Archive navigation count must use the customer count");
assert.doesNotMatch(app, /is_active===false\)\.length\.length/,
  "Archive navigation count must not contain a double length access");
assert.match(app, /onclick="printReceipt\(\)"/,
  "Office collection receipt must retain its print action");
assert.match(app, /إرسال الإيصال عبر واتساب/,
  "Receipt WhatsApp action must remain available as a separate optional action");
assert.match(app, /value:\x27قبض بالمكتب\x27,label:\x27قبض بالمكتب — إيصال مع خيار الطباعة وواتساب\x27/,
  "Office payment must keep receipt actions optional");
assert.match(app, /value:\x27Wish Money\x27,label:\x27Wish Money — إيصال مع خيار الطباعة وواتساب\x27/,
  "Wish Money payment must keep receipt actions optional");
assert.doesNotMatch(app, /update\(\{\s*amount_paid/,
  "Browser must not compete with the database payment trigger for invoice totals");
assert.match(app, /status:'queued',meta_message_id:data\.queued_request_uuid\|\|data\.message_id\|\|null,sent_at:null/,
  "Queue UUID must be retained first for provider status lookup; queue acceptance is not a sent timestamp");

assert.match(app, /let modalSaving=false;[\s\S]*?if\(modalSaving\)return[;\s\S]*?saveButton\.disabled=true[;\s\S]*?finally\{modalSaving=false;saveButton\.disabled=false;/,
  "Modal save must prevent repeated taps while an asynchronous save is in progress");

const executableSql = /\b(?:CREATE|ALTER|DROP|GRANT|REVOKE)\s+(?:TABLE|POLICY|FUNCTION|ROLE|INDEX|TRIGGER|TYPE|SCHEMA)\b/i;
assert.equal(executableSql.test(collectorsSql), false,
  "Legacy collectors.sql must remain non-executable until tenant RLS is ready");
assert.equal(executableSql.test(permissionsSql), false,
  "Legacy collector_permissions.sql must remain non-executable until tenant RLS is ready");

assert.match(searchPathHardeningSql, /ALTER FUNCTION public\.prevent_delete_linked_collector\(\)\s+SET search_path = '';/i,
  "The isolated linked-collector trigger hardening must pin an empty search_path");
assert.doesNotMatch(searchPathHardeningSql, /\b(?:CREATE|DROP)\s+(?:TABLE|POLICY|FUNCTION|TRIGGER)\b/i,
  "The isolated search_path hardening must not replace schema objects or trigger behavior");

assert.match(app, /window\.openCollectorPermissions=async id=>\{[\s\S]*?data-collector-permission[\s\S]*?company_admin_update_collector/,
  "Collector permission switches must save through the company-admin RPC");
assert.match(app, /company_admin_list_collectors/,
  "Company admins must load collector roles and permissions from the protected listing RPC");
assert.doesNotMatch(app, /from\('collectors'\)\.update\(\{permissions\}\)/,
  "Browser must not write collector permissions directly");
assert.doesNotMatch(app, /from\('collectors'\)\.delete\(/,
  "Collector accounts must be deactivated, never hard-deleted from the browser");
assert.match(tenancyCutover, /create or replace function private\.prevent_company_collector_hard_delete[\s\S]*?Collector accounts must be deactivated, not deleted/,
  "The database must reject hard deletion of collector history");
assert.match(app, /value:'collector_supervisor'/,
  "Collector Supervisor must be an optional company-scoped role");
assert.match(app, /collectorPermissionFields\(\{\}\)/,
  "Collector creation must expose the seven independent permission switches");
assert.match(tenancyCutover, /collector_can_access_customer\(id,company_id,private\.has_collector_permission\(company_id,'view_only_due_invoices'\)\)/,
  "The due-only switch must control assigned-customer visibility on the server");
assert.match(tenancyCutover, /private\.has_company_role\(w\.company_id,array\['collector_supervisor'\]\)[\s\S]*?private\.has_collector_permission\(w\.company_id,'is_super_collector'\)/,
  "Supervisor wallet totals must remain read-only and require the supervisor switch");

assert.match(app, /db\.functions\.invoke\('create-collector'/,
  "New collector accounts must be created through the tenant-authorized Edge Function");
assert.doesNotMatch(app, /from\('collectors'\)\.insert\(payload\)/,
  "Browser must not create collector rows directly");
assert.match(app, /if\(collectorLogin\.password\)throw new Error\([\s\S]*?تغيير كلمة مرور الجابي متوقف/,
  "Existing collector profile edits must not change login passwords");
assert.match(app, /if\(collectorLogin\.email&&collectorLogin\.email!==String\(record\.login_email\|\|''\)\.trim\(\)\)throw new Error\(/,
  "Existing collector profile edits must not change login email");
assert.doesNotMatch(app, /if\(k===\x27collector\x27&&collectorId\)\{const \{error\}=await db\.functions\.invoke\(\x27create-collector\x27/,
  "Collector provisioning must not run after mutating a collector row");

assert.ok(provision.includes('if (!/^\\S+@\\S+\\.\\S+$/.test(email))'),
  "Collector provisioning must use a valid email-format check");
assert.match(provision, /caller\.auth\.getUser\(\)/,
  "Collector provisioning must authenticate the caller from the bearer token");
assert.match(provision, /admin\.auth\.admin\.createUser/,
  "Auth user creation must use the server-side Admin API");
assert.match(provision, /admin\.rpc\("create_company_collector"/,
  "Collector membership and company link must be created through the authorized database RPC");
assert.match(provision, /Company ID must not be supplied by the browser/,
  "Collector provisioning must not trust a browser-supplied company ID");
assert.match(provision, /admin\.auth\.admin\.deleteUser/,
  "Failed database linking must attempt to roll back the newly created Auth user");
assert.doesNotMatch(provision, /f4de7792-3589-4882-a033-3791fd4d7a9d|56fd8685-73dc-434a-84ac-8897467f558c|741cff89-66fa-45b7-83a2-b37ada8b38ee/,
  "Collector provisioning must not rely on hard-coded administrator UUIDs");
assert.match(tenancyCutover, /create or replace function public\.create_company_collector/,
  "The tenant cutover must provide a server-side collector provisioning RPC");
assert.match(tenancyCutover, /m.user_id=p_actor_user_id and m.is_active and m.role='company_admin'/,
  "Only the authenticated company admin identity may provision collectors through the server boundary");
assert.match(tenancyCutover, /p_role not in \('collector','collector_supervisor'\)/,
  "Collector provisioning may create only Collector or company-scoped Collector Supervisor roles");
assert.match(tenancyCutover, /Exactly the seven approved boolean switches|Collector permissions must contain exactly the seven approved boolean switches/,
  "Collector provisioning must validate the seven independent boolean switches");
assert.match(tenancyCutover, /create or replace function public\.company_admin_list_collectors/);
assert.match(tenancyCutover, /create or replace function public\.company_admin_update_collector/);
assert.match(provision, /role !== "collector" && role !== "collector_supervisor"/,
  "Edge Function must allow only the two company-scoped collector roles");
assert.match(provision, /p_permissions: permissions/,
  "Edge Function must pass the validated seven switches to the server RPC");
assert.match(tenancyCutover, /insert into private\.company_memberships\(company_id,user_id,role,is_active,permissions\)/,
  "Collector provisioning must create a company-scoped membership");
assert.match(tenancyCutover, /insert into public\.collectors\(company_id,name,phone,is_active,auth_user_id,login_email\)/,
  "Collector provisioning must link the Auth user to the tenant-scoped collector record");
assert.match(tenancyCutover, /create or replace function public\.platform_create_company/,
  "Platform company creation must use an authenticated public RPC boundary");
assert.match(tenancyCutover, /create or replace function public\.platform_list_companies/,
  "Platform company listing must be protected by the Platform Super Admin role");
assert.match(tenancyCutover, /create or replace function public\.get_my_company_messaging_profile/,
  "Active company members may read only their own safe payment phone and message templates");
assert.match(app, /db\.rpc\('get_my_company_messaging_profile'/,
  "Collector UI must load its company messaging profile without admin settings access");
assert.match(tenancyCutover, /create or replace function public\.update_my_company_settings/,
  "Company settings must be updated through a company-admin-only RPC");
assert.match(createCompany, /caller\.auth\.getUser\(\)/,
  "Company creation must authenticate the platform caller");
assert.match(createCompany, /caller\.rpc\("platform_create_company"/,
  "Company creation must use the Platform Super Admin RPC");
assert.match(createCompany, /admin\.auth\.admin\.deleteUser/,
  "Failed company creation must attempt to remove the newly created admin Auth user");
assert.match(app, /id="platformCompaniesNav" class="hidden" data-page="companies"/,
  "Platform company management navigation must start hidden");
assert.match(app, /db\.functions\.invoke\('create-company'/,
  "Platform company creation must use the protected Edge Function");
assert.match(app, /db\.rpc\('get_my_company_settings'/,
  "Company settings must load from the authenticated tenant settings RPC");
assert.match(app, /companyAdminSettingsAccess\?reminderTemplatesEditor\(\)\+outageMessagesEditor\(\)/,
  "Only company admins may edit reminder templates or launch network-wide outage broadcasts");
assert.match(app, /db\.rpc\('update_my_company_settings'/,
  "Reminder and outage templates must persist in company-scoped database settings, not browser-only storage");
assert.match(app, /db\.rpc\('update_my_company_settings'/,
  "Company settings must save through the server-side tenant RPC");


assert.match(app, /const tableHeads=isPartial\?\[.*?\]:\['اسم المشترك','المتبقي عليهم',''\]/,
  "Pending must hide phone, invoice count, invoice total, and paid amount while retaining the remaining balance");
assert.match(app, /map\(g=>isPartial\?\[.*?\]:\[.*?money\(g\.remaining\)/,
  "Pending rows must contain only subscriber identity, remaining balance, and profile action; Partial rows remain detailed");


assert.match(app, /if\(k==='payment'\)\{payload\.amount=Number\(payload\.amount\);[\s\S]*?if\(!\(payload\.amount>0\)\)[\s\S]*?if\(payload\.amount>remaining\)/,
  "Payment creation must validate a positive amount and reject overpayment against the outstanding invoice balance");
assert.match(app, /payload\.receipt_number='REC-'\+Date\.now\(\)\.toString\(\)\.slice\(-8\)/,
  "Every saved payment must receive a receipt reference");
assert.match(app, /\(\{service:'services',invoice:'invoices',payment:'payments',expense:'expenses'\}\)\[k\]\)\.insert\(payload\)/,
  "Payment records must be inserted into the authoritative payments table");
assert.match(app, /if\(k==='payment'&&savedPayment\)\{showReceipt\(savedPayment,null\);\}/,
  "A confirmed payment insert must open its receipt view");
assert.match(app, /function receiptInfo\(p\)\{const inv=cache\.invoices\.find\(v=>v\.id===p\.invoice_id\)/,
  "Receipt details must be derived from the saved payment and its invoice");
assert.doesNotMatch(app, /from\('receipts'\)\.insert\(/,
  "The browser must not create a second independent receipt ledger alongside payments");
assert.match(app, /delete payload\.total;delete payload\.subscription_months;/,
  "Invoice inserts must omit the database-generated total column");


const companyAdminBoundary = read("../docs/company-admin-creation-boundary.md");
assert.match(companyAdminBoundary, /Only the platform owner[\s\S]*?may create an ISP company and assign its initial company administrator/i,
  "Only the platform owner may create ISP companies and assign their initial company admins");
assert.match(companyAdminBoundary, /Can create, edit, and deactivate \*\*Collector\*\*(?: and optional \*\*Collector Supervisor\*\*)? accounts/i,
  "A company admin may manage collectors only");
assert.match(companyAdminBoundary, /Cannot create another Admin account/i,
  "A company admin must not create another admin");
assert.match(companyAdminBoundary, /Cannot create another ISP company/i,
  "A company admin must not create another ISP company");
assert.match(companyAdminBoundary, /server rejects any role escalation field/i,
  "Collector provisioning must reject role escalation server-side");
assert.ok(/authorization is enforced in database\/RPC\/Edge Function boundaries/i.test(companyAdminBoundary),
  "The role boundary must be enforced server-side, not only in the UI");

const supervisorPolicyNames = [
  "supervisor_read_company_collectors",
  "supervisor_read_company_payments",
  "supervisor_read_company_wallet",
];
for (const policy of supervisorPolicyNames) {
  const start = tenancyCutover.indexOf("create policy " + policy);
  assert.notEqual(start, -1, policy + " must exist in the tenant cutover");
  const end = tenancyCutover.indexOf(";", start);
  const body = tenancyCutover.slice(start, end);
  assert.match(body, /for select/i, policy + " must be read-only");
  assert.match(body, /private\.current_company_id\(\)/,
    policy + " must be limited to the current company");
  assert.match(body, /private\.has_company_role\(company_id,array\['collector_supervisor'\]\)/,
    policy + " must require the company-scoped supervisor role");
  assert.match(body, /private\.has_collector_permission\(company_id,'is_super_collector'\)/,
    policy + " must require the approved is_super_collector switch");
}
console.log("Collector security guard checks passed.");

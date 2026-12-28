import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization") || "";
  if (!authorization.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!supabaseUrl || !anonKey || !serviceRoleKey) {
    return json({ error: "Server-side Supabase configuration is incomplete." }, 500);
  }

  const caller = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const admin = createClient(supabaseUrl, serviceRoleKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  const { data: authData, error: authError } = await caller.auth.getUser();
  if (authError || !authData.user) return json({ error: "Invalid session" }, 401);

  let body: Record<string, unknown>;
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  // Company identity is always resolved by the database from the authenticated caller.
  if ("company_id" in body || "companyId" in body) {
    return json({ error: "Company ID must not be supplied by the browser." }, 400);
  }

  const name = String(body.name || "").trim();
  const phone = String(body.phone || "").trim();
  const email = String(body.email || "").trim().toLowerCase();
  const password = String(body.password || "");
  const role = String(body.role || "collector");
  const permissionKeys = [
    "view_only_due_invoices",
    "view_dashboard_values",
    "can_create_invoice",
    "allow_partial_collect",
    "can_create_invoice_with_auto_renew",
    "can_view_transactions_mobile",
    "is_super_collector",
  ] as const;
  const permissionsInput = body.permissions === undefined ? {} : body.permissions;
  if (!permissionsInput || typeof permissionsInput !== "object" || Array.isArray(permissionsInput)) {
    return json({ error: "Collector permissions must be an object of boolean switches." }, 400);
  }
  const suppliedKeys = Object.keys(permissionsInput as Record<string, unknown>);
  if (suppliedKeys.some((key) => !permissionKeys.includes(key as typeof permissionKeys[number]))) {
    return json({ error: "Unknown collector permission supplied." }, 400);
  }
  const permissions: Record<string, boolean> = {};
  for (const key of permissionKeys) {
    const value = (permissionsInput as Record<string, unknown>)[key];
    if (value !== undefined && typeof value !== "boolean") {
      return json({ error: "Permission " + key + " must be boolean." }, 400);
    }
    permissions[key] = value === true;
  }
  if (name.length < 2 || name.length > 120) return json({ error: "Collector name must contain 2 to 120 characters." }, 400);
  if (!/^\\S+@\\S+\\.\\S+$/.test(email)) return json({ error: "A valid login email is required." }, 400);
  if (password.length < 8 || password.length > 128) return json({ error: "Password must contain 8 to 128 characters." }, 400);
  if (role !== "collector" && role !== "collector_supervisor") {
    return json({ error: "Only Collector or Collector Supervisor accounts may be created." }, 400);
  }

  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { display_name: name },
  });
  if (createError || !created.user) {
    return json({ error: createError?.message || "Could not create the collector login." }, 400);
  }

  const { data: collectorId, error: linkError } = await admin.rpc("create_company_collector", {
    p_actor_user_id: authData.user.id,
    p_new_user_id: created.user.id,
    p_name: name,
    p_phone: phone || null,
    p_login_email: email,
    p_role: role,
    p_permissions: permissions,
  });

  if (linkError || !collectorId) {
    // Compensate for Auth creation if the tenant-scoped database transaction rejects the link.
    const { error: rollbackError } = await admin.auth.admin.deleteUser(created.user.id);
    if (rollbackError) {
      console.error("Collector rollback failed; orphan Auth user requires secure cleanup:", rollbackError.message);
    }
    const denied = /Company Admin permission required/i.test(linkError?.message || "");
    return json({
      error: denied ? "Only this company's Company Admin can create collector accounts." : (linkError?.message || "Collector account could not be linked to the company."),
      code: denied ? "COMPANY_ADMIN_REQUIRED" : "COLLECTOR_PROVISIONING_FAILED",
      rollback_completed: !rollbackError,
    }, denied ? 403 : 400);
  }

  return json({ success: true, collector_id: collectorId, email, role, permissions });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

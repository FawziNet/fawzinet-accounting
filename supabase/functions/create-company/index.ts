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
  const name = String(body.name || "").trim();
  const slug = String(body.slug || "").trim().toLowerCase();
  const adminEmail = String(body.admin_email || "").trim().toLowerCase();
  const adminPassword = String(body.admin_password || "");
  const wishMoneyPhone = String(body.wish_money_phone || "").replace(/\D/g, "");

  if (name.length < 2 || name.length > 120) return json({ error: "Company name must contain 2 to 120 characters." }, 400);
  if (!/^[a-z0-9][a-z0-9-]{1,62}$/.test(slug)) return json({ error: "Company slug must use 2 to 63 lowercase letters, numbers, or hyphens." }, 400);
  if (!/^\S+@\S+\.\S+$/.test(adminEmail)) return json({ error: "A valid initial Company Admin email is required." }, 400);
  if (adminPassword.length < 8 || adminPassword.length > 128) return json({ error: "Initial admin password must contain 8 to 128 characters." }, 400);
  if (wishMoneyPhone && !/^\d{8,15}$/.test(wishMoneyPhone)) return json({ error: "Wish Money phone must contain 8 to 15 digits." }, 400);

  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email: adminEmail,
    password: adminPassword,
    email_confirm: true,
    user_metadata: { display_name: name + " Admin" },
  });
  if (createError || !created.user) {
    return json({ error: createError?.message || "Could not create the initial Company Admin login." }, 400);
  }

  const { data: companyId, error: companyError } = await caller.rpc("platform_create_company", {
    p_name: name,
    p_slug: slug,
    p_initial_admin: created.user.id,
    p_wish_money_phone: wishMoneyPhone || null,
  });
  if (companyError || !companyId) {
    const { error: rollbackError } = await admin.auth.admin.deleteUser(created.user.id);
    if (rollbackError) console.error("Company admin rollback failed; orphan Auth user requires secure cleanup:", rollbackError.message);
    const denied = /Platform Super Admin only/i.test(companyError?.message || "");
    return json({
      error: denied ? "Only the Platform Super Admin can create ISP companies and appoint their first admin." : (companyError?.message || "Company creation failed."),
      code: denied ? "PLATFORM_SUPER_ADMIN_REQUIRED" : "COMPANY_CREATION_FAILED",
      rollback_completed: !rollbackError,
    }, denied ? 403 : 400);
  }

  return json({ success: true, company_id: companyId, name, slug, admin_email: adminEmail });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const callerClient = createClient(url, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user: caller }, error: callerError } = await callerClient.auth.getUser();
  if (callerError || !caller) return json({ error: "Invalid session" }, 401);

  const admin = createClient(url, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  // Only the explicitly configured owner account may provision collector logins.
  // A normal authenticated user who is not a collector is NOT an administrator.
  const adminUserIds = new Set([
    "f4de7792-3589-4882-a033-3791fd4d7a9d",
    "56fd8685-73dc-434a-84ac-8897467f558c",
    "741cff89-66fa-45b7-83a2-b37ada8b38ee",
  ]);
  if (!adminUserIds.has(caller.id)) {
    return json({ error: "Only the Fawzinet owner can create collector accounts." }, 403);
  }

  const { data: callerCollector, error: roleError } = await admin
    .from("collectors").select("id").eq("auth_user_id", caller.id).maybeSingle();
  if (roleError) return json({ error: roleError.message }, 500);
  if (callerCollector) return json({ error: "Collectors cannot create accounts." }, 403);

  let body: { collector_id?: string; email?: string; password?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const collectorId = String(body.collector_id || "");
  const email = String(body.email || "").trim().toLowerCase();
  const password = String(body.password || "");
  if (!collectorId) return json({ error: "collector_id is required" }, 400);
  if (!email || !/^[^\\s@]+@[^\\s@]+\\.[^\\s@]+$/.test(email)) {
    return json({ error: "Enter a valid collector login email." }, 400);
  }

  const { data: collector, error: collectorError } = await admin
    .from("collectors").select("id,name,is_active,auth_user_id,login_email")
    .eq("id", collectorId).maybeSingle();
  if (collectorError) return json({ error: collectorError.message }, 500);
  if (!collector || collector.is_active === false) return json({ error: "Collector not found or inactive." }, 404);
  if (!collector.auth_user_id && password.length < 8) {
    return json({ error: "A password of at least 8 characters is required for a new collector login." }, 400);
  }
  if (collector.auth_user_id && password && password.length < 8) {
    return json({ error: "A new password must contain at least 8 characters." }, 400);
  }

  if (collector.auth_user_id) {
    const updates: { email: string; email_confirm: boolean; password?: string } = { email, email_confirm: true };
    if (password) updates.password = password;
    const { data, error } = await admin.auth.admin.updateUserById(collector.auth_user_id, updates);
    if (error || !data.user) return json({ error: error?.message || "Could not update collector login." }, 400);
    const { error: linkError } = await admin.from("collectors").update({ login_email: email }).eq("id", collectorId);
    if (linkError) return json({ error: linkError.message }, 500);
    return json({ collector_id: collectorId, email, updated: true });
  }

  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { role: "collector", collector_id: collectorId },
  });
  if (createError || !created.user) return json({ error: createError?.message || "Could not create collector login." }, 400);

  const { error: linkError } = await admin.from("collectors")
    .update({ auth_user_id: created.user.id, login_email: email })
    .eq("id", collectorId);
  if (linkError) {
    await admin.auth.admin.deleteUser(created.user.id);
    return json({ error: linkError.message }, 500);
  }

  return json({ collector_id: collectorId, email, created: true });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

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

  // Use the same database-backed administrator check as the application login.
  // This avoids hard-coded auth user IDs becoming stale when the owner account changes.
  const { data: isAdmin, error: adminCheckError } = await callerClient.rpc("is_fawzinet_admin");
  if (adminCheckError) return json({ error: "Could not verify administrator permissions: " + adminCheckError.message }, 500);
  if (isAdmin !== true) return json({ error: "Only a FawziNet administrator can create collector accounts." }, 403);

  const { data: callerCollector, error: roleError } = await admin
    .from("collectors").select("id").eq("auth_user_id", caller.id).maybeSingle();
  if (roleError) return json({ error: roleError.message }, 500);
  if (callerCollector) return json({ error: "Collectors cannot create accounts." }, 403);

  let body: { collector_id?: string; action?: string; email?: string; password?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }
  const collectorId = String(body.collector_id || "");
  if (!collectorId) return json({ error: "collector_id is required" }, 400);

  const { data: collector, error: collectorError } = await admin
    .from("collectors").select("id,name,is_active,auth_user_id")
    .eq("id", collectorId).maybeSingle();
  if (collectorError) return json({ error: collectorError.message }, 500);
  if (!collector || collector.is_active === false) return json({ error: "Collector not found or inactive" }, 404);
  const localPart = collectorId.replaceAll("-", "").slice(0, 12);
  const storedLogin = await admin.from("collectors").select("login_email").eq("id", collectorId).single();
  if (storedLogin.error) return json({ error: storedLogin.error.message }, 500);
  const email = String(body.email || storedLogin.data?.login_email || `collector-${localPart}@login.fawzinet.local`).trim().toLowerCase();
  if (!email.includes("@") || !email.split("@")[1]?.includes(".")) return json({ error: "A valid collector email is required." }, 400);
  const username = email.split("@")[0];
  const randomPassword = () => {
    const bytes = new Uint8Array(18);
    crypto.getRandomValues(bytes);
    return Array.from(bytes, b => "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789!@#$"[b % 60]).join("");
  };

  if (body.action === "reset_password") {
    if (!collector.auth_user_id) return json({ error: "This collector does not have a login yet." }, 409);
    const password = body.password || randomPassword();
    if (password.length < 8) return json({ error: "Password must contain at least 8 characters." }, 400);
    const { error: passwordError } = await admin.auth.admin.updateUserById(collector.auth_user_id, { password, email });
    if (passwordError) return json({ error: passwordError.message }, 400);
    const { error: emailLinkError } = await admin.from("collectors").update({ login_email: email }).eq("id", collectorId);
    if (emailLinkError) return json({ error: emailLinkError.message }, 500);
    return json({ collector_id: collectorId, username, email, password });
  }
  if (collector.auth_user_id) return json({ error: "This collector already has a login." }, 409);

  const password = String(body.password || randomPassword());
  if (password.length < 8) return json({ error: "Password must contain at least 8 characters." }, 400);
  const { data: created, error: createError } = await admin.auth.admin.createUser({
    email,
    password,
    email_confirm: true,
    user_metadata: { role: "collector", collector_id: collectorId },
  });
  if (createError || !created.user) return json({ error: createError?.message || "Could not create auth user" }, 400);

  const { error: linkError } = await admin.from("collectors")
    .update({ auth_user_id: created.user.id, login_email: email })
    .eq("id", collectorId);
  if (linkError) {
    await admin.auth.admin.deleteUser(created.user.id);
    return json({ error: linkError.message }, 500);
  }

  return json({ collector_id: collectorId, username, email, password });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

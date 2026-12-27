import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

const INSTANCE_ID = "a38e9aa9-d30b-410d-b0bf-42dcd3bd6831";
const ADMIN_USER_ID = "f4de7792-3589-4882-a033-3791fd4d7a9d";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const hypersenderKey = Deno.env.get("HYPERSENDER_API_KEY");
  const missingSecrets = [
    !supabaseUrl ? "SUPABASE_URL" : null,
    !anonKey ? "SUPABASE_ANON_KEY" : null,
    !serviceKey ? "SUPABASE_SERVICE_ROLE_KEY" : null,
    !hypersenderKey ? "HYPERSENDER_API_KEY" : null,
  ].filter(Boolean);
  if (missingSecrets.length) {
    console.error("WhatsApp configuration missing:", missingSecrets.join(", "));
    return json({ error: "WhatsApp integration is missing server configuration.", missing: missingSecrets }, 500);
  }

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  let callerResult;
  try {
    callerResult = await callerClient.auth.getUser();
  } catch (error) {
    console.error("WhatsApp auth lookup failed:", error);
    return json({ error: "Supabase authentication lookup failed.", detail: error instanceof Error ? error.message : String(error), stage: "auth_lookup" }, 500);
  }
  const { data: { user: caller }, error: authError } = callerResult;
  if (authError || !caller) return json({ error: "Invalid session", detail: authError?.message || null, stage: "auth_validation" }, 401);
  if (caller.id !== ADMIN_USER_ID) {
    return json({ error: "Only the Fawzinet administrator can send WhatsApp messages." }, 403);
  }

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });
  let collectorResult;
  try {
    collectorResult = await admin
      .from("collectors").select("id").eq("auth_user_id", caller.id).maybeSingle();
  } catch (error) {
    console.error("WhatsApp collector lookup threw:", error);
    return json({ error: "Supabase collector lookup failed.", detail: error instanceof Error ? error.message : String(error), stage: "collector_lookup" }, 500);
  }
  const { data: collector, error: collectorError } = collectorResult;
  if (collectorError) {
    console.error("WhatsApp collector lookup error:", collectorError);
    return json({ error: "Supabase collector lookup failed.", detail: collectorError.message, code: collectorError.code || null, stage: "collector_lookup" }, 500);
  }
  if (collector) return json({ error: "Collector accounts cannot send WhatsApp broadcasts." }, 403);

  let body: { phone?: string; message?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  let phone = String(body.phone || "").replace(/\D/g, "").replace(/^00/, "");
  if (phone.startsWith("0")) phone = "961" + phone.slice(1);
  else if (phone.length === 8) phone = "961" + phone;
  const message = String(body.message || "").trim();

  if (!/^\d{10,15}$/.test(phone)) return json({ error: "رقم هاتف المشترك غير صالح أو غير مكتمل." }, 400);
  if (!message || message.length > 4096) return json({ error: "نص الرسالة فارغ أو أطول من الحد المسموح." }, 400);

  let response: Response;
  try {
    response = await fetch(`https://app.hypersender.com/api/whatsapp/v2/${INSTANCE_ID}/send-text-safe`, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${hypersenderKey}`,
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
      body: JSON.stringify({ chatId: `${phone}@c.us`, text: message, link_preview: false }),
    });
  } catch (error) {
    console.error("Hypersender network request failed:", error);
    return json({ error: "Could not connect to Hypersender.", detail: error instanceof Error ? error.message : String(error), stage: "hypersender_fetch" }, 502);
  }

  const raw = await response.text();
  let result: Record<string, unknown> = {};
  try { result = raw ? JSON.parse(raw) : {}; } catch { result = { raw_response: raw.slice(0, 500) }; }
  if (!response.ok) {
    const detail = String(result.error || result.message || result.raw_response || `Hypersender returned HTTP ${response.status}`);
    return json({ error: detail, provider_status: response.status }, 502);
  }
  return json({
    success: true,
    accepted: true,
    status: String(result.status || (result.queued ? "QUEUED" : "PENDING")),
    queued_request_uuid: result.queued_request_uuid || null,
    message_id: (result.key && typeof result.key === "object" && "id" in result.key) ? result.key.id : null,
    recipient: phone,
    note: "Hypersender accepted the request. This does not by itself confirm delivery.",
  });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

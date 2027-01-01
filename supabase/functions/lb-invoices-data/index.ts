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

  const url = Deno.env.get("SUPABASE_URL")!;
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY")!;
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!serviceKey) return json({ error: "Server data access is not configured." }, 503);

  const caller = createClient(url, anonKey, {
    global: { headers: { Authorization: authorization } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user }, error: authError } = await caller.auth.getUser();
  if (authError || !user) return json({ error: "Invalid session." }, 401);

  const admin = createClient(url, serviceKey, { auth: { persistSession: false, autoRefreshToken: false } });
  const { data: collector, error: collectorError } = await admin
    .from("collectors").select("id").eq("auth_user_id", user.id).eq("is_active", true).maybeSingle();
  if (collectorError || !collector) return json({ error: "هذا الحساب غير مربوط بجابٍ فعّال في FawziNet." }, 403);

  const { data: assigned, error: assignedError } = await admin
    .from("customers").select("id").eq("collector_id", collector.id);
  if (assignedError) return json({ error: "تعذّرت قراءة المشتركين المعيّنين لهذا الجابي." }, 500);
  const customerIds = (assigned || []).map((row) => row.id);
  const { data: services, error: servicesError } = await admin
    .from("services").select("id,name,price,is_active").eq("is_active", true).order("name");
  if (servicesError) return json({ error: "تعذّرت مزامنة الخدمات." }, 500);

  let customerServices: unknown[] = [];
  if (customerIds.length) {
    const { data, error } = await admin
      .from("customer_services").select("customer_id,service_id,service_name,price")
      .in("customer_id", customerIds);
    if (error) return json({ error: "تعذّرت مزامنة خدمات المشتركين." }, 500);
    customerServices = data || [];
  }
  return json({ services: services || [], customer_services: customerServices });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

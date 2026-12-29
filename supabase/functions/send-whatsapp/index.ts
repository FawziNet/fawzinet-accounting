import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const INSTANCE_ID = "a38e9aa9-d30b-410d-b0bf-42dcd3bd6831";
const ADMIN_USER_ID = "f4de7792-3589-4882-a033-3791fd4d7a9d";
const RECEIPT_BUCKET = "whatsapp-receipts-private";

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceRoleKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const hypersenderKey = Deno.env.get("HYPERSENDER_API_KEY");
  const missingSecrets = [
    !supabaseUrl ? "SUPABASE_URL" : null,
    !anonKey ? "SUPABASE_ANON_KEY" : null,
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

  let body: { phone?: string; message?: string; imageBase64?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  let phone = String(body.phone || "").replace(/\\D/g, "").replace(/^00/, "");
  if (phone.startsWith("0")) phone = "961" + phone.slice(1);
  else if (phone.length === 8) phone = "961" + phone;
  const message = String(body.message || "").trim();
  if (!/^\\d{10,15}$/.test(phone)) return json({ error: "رقم هاتف المشترك غير صالح أو غير مكتمل." }, 400);
  if (!message || message.length > 4096) return json({ error: "نص الرسالة فارغ أو أطول من الحد المسموح." }, 400);

  let providerUrl = `https://app.hypersender.com/api/whatsapp/v2/${INSTANCE_ID}/send-text-safe`;
  let providerBody: Record<string, unknown> = { chatId: `${phone}@c.us`, text: message, link_preview: false };

  if (body.imageBase64) {
    if (!serviceRoleKey) return json({ error: "إعداد تخزين صور الإيصالات غير مكتمل على الخادم." }, 500);
    const dataUrl = String(body.imageBase64);
    const match = dataUrl.match(/^data:image\\/(png);base64,([A-Za-z0-9+/=]+)$/);
    if (!match) return json({ error: "صيغة صورة الإيصال غير صالحة." }, 400);
    const encoded = match[2];
    if (encoded.length > 3_000_000) return json({ error: "صورة الإيصال أكبر من الحد المسموح." }, 413);
    const bytes = Uint8Array.from(atob(encoded), (char) => char.charCodeAt(0));
    const storageHeaders = { Authorization: `Bearer ${serviceRoleKey}`, apikey: serviceRoleKey };
    const bucketResponse = await fetch(`${supabaseUrl}/storage/v1/bucket`, {
      method: "POST",
      headers: { ...storageHeaders, "Content-Type": "application/json" },
      body: JSON.stringify({ id: RECEIPT_BUCKET, name: RECEIPT_BUCKET, public: false, file_size_limit: 2500000, allowed_mime_types: ["image/png"] }),
    });
    if (!bucketResponse.ok && bucketResponse.status !== 409) {
      const detail = await bucketResponse.text();
      console.error("Private receipt bucket setup failed:", detail.slice(0, 500));
      return json({ error: "تعذّر تجهيز التخزين الخاص لصورة الإيصال." }, 500);
    }

    const objectPath = `receipts/${crypto.randomUUID()}.png`;
    const uploadResponse = await fetch(`${supabaseUrl}/storage/v1/object/${RECEIPT_BUCKET}/${objectPath}`, {
      method: "POST",
      headers: { ...storageHeaders, "Content-Type": "image/png", "x-upsert": "false" },
      body: bytes,
    });
    if (!uploadResponse.ok) {
      const detail = await uploadResponse.text();
      console.error("Private receipt image upload failed:", detail.slice(0, 500));
      return json({ error: "تعذّر حفظ صورة الإيصال مؤقتاً لإرسالها." }, 502);
    }

    const signedResponse = await fetch(`${supabaseUrl}/storage/v1/object/sign/${RECEIPT_BUCKET}/${objectPath}`, {
      method: "POST",
      headers: { ...storageHeaders, "Content-Type": "application/json" },
      body: JSON.stringify({ expiresIn: 900 }),
    });
    if (!signedResponse.ok) {
      const detail = await signedResponse.text();
      console.error("Private receipt signed URL failed:", detail.slice(0, 500));
      return json({ error: "تعذّر إنشاء رابط مؤقت وآمن لصورة الإيصال." }, 502);
    }
    const signedData = await signedResponse.json();
    const signedPath = String(signedData.signedURL || signedData.signedUrl || "");
    if (!signedPath) return json({ error: "لم يتم إنشاء رابط صورة الإيصال." }, 502);
    const imageUrl = signedPath.startsWith("http") ? signedPath : `${supabaseUrl}/storage/v1${signedPath.startsWith("/") ? signedPath : `/${signedPath}`}`;
    providerUrl = `https://app.hypersender.com/api/whatsapp/v2/${INSTANCE_ID}/send-image`;
    providerBody = { chatId: `${phone}@c.us`, url: imageUrl, caption: message };
    // The object stays private. Its signed URL expires after 15 minutes; old objects are
    // removed opportunistically on later receipt sends, so customer details are never public.
    try {
      const listResponse = await fetch(`${supabaseUrl}/storage/v1/object/list/${RECEIPT_BUCKET}`, {
        method: "POST",
        headers: { ...storageHeaders, "Content-Type": "application/json" },
        body: JSON.stringify({ prefix: "receipts/", limit: 100, offset: 0, sortBy: { column: "created_at", order: "asc" } }),
      });
      if (listResponse.ok) {
        const objects = await listResponse.json();
        const cutoff = Date.now() - 48 * 60 * 60 * 1000;
        const expired = (Array.isArray(objects) ? objects : [])
          .filter((item: Record<string, unknown>) => item.created_at && new Date(String(item.created_at)).getTime() < cutoff)
          .map((item: Record<string, unknown>) => `receipts/${String(item.name || "")}`)
          .filter((path: string) => path !== "receipts/");
        if (expired.length) {
          await fetch(`${supabaseUrl}/storage/v1/object/${RECEIPT_BUCKET}`, {
            method: "DELETE",
            headers: { ...storageHeaders, "Content-Type": "application/json" },
            body: JSON.stringify({ prefixes: expired }),
          });
        }
      }
    } catch (cleanupError) {
      console.warn("Old private receipt image cleanup skipped:", cleanupError);
    }
  }

  let response: Response;
  try {
    response = await fetch(providerUrl, {
      method: "POST",
      headers: {
        "Authorization": `Bearer ${hypersenderKey}`,
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
      body: JSON.stringify(providerBody),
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
    media: Boolean(body.imageBase64),
    note: "Hypersender accepted the request. This does not by itself confirm delivery.",
  });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const INSTANCE_ID = "a38e9aa9-d30b-410d-b0bf-42dcd3bd6831";
const ADMIN_IDS = new Set([
  "f4de7792-3589-4882-a033-3791fd4d7a9d",
  "56fd8685-73dc-434a-84ac-8897467f558c",
  "741cff89-66fa-45b7-83a2-b37ada8b38ee",
]);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization") || "";
  if (!authHeader.startsWith("Bearer ")) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const hypersenderKey = Deno.env.get("HYPERSENDER_API_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey || !hypersenderKey) {
    return json({ error: "Hypersender is not fully configured on the server. Check HYPERSENDER_API_KEY and Supabase function secrets." }, 503);
  }

  const callerClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: { user: caller }, error: authError } = await callerClient.auth.getUser();
  if (authError || !caller) return json({ error: "Invalid session" }, 401);

  const admin = createClient(supabaseUrl, serviceKey, {
    auth: { persistSession: false, autoRefreshToken: false },
  });

  let body: { phone?: string; message?: string; payment_id?: string; imageBase64?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  let phone = "";
  let message = "";
  const isAdmin = ADMIN_IDS.has(caller.id);
  let collector: { id: string; is_active: boolean } | null = null;

  if (!isAdmin) {
    const { data, error } = await admin.from("collectors")
      .select("id,is_active").eq("auth_user_id", caller.id).maybeSingle();
    if (error) return json({ error: error.message }, 500);
    collector = data;
    if (!collector || !collector.is_active) return json({ error: "Only an active collector can send a payment confirmation." }, 403);
    if (!body.payment_id) return json({ error: "payment_id is required for collector accounts." }, 400);

    const { data: payment, error: paymentError } = await admin.from("payments")
      .select("*").eq("id", body.payment_id).maybeSingle();
    if (paymentError) return json({ error: paymentError.message }, 500);
    if (!payment || payment.collector_id !== collector.id) return json({ error: "This payment does not belong to the signed-in collector." }, 403);

    const { data: invoice, error: invoiceError } = await admin.from("invoices")
      .select("*").eq("id", payment.invoice_id).maybeSingle();
    if (invoiceError) return json({ error: invoiceError.message }, 500);
    if (!invoice) return json({ error: "Invoice not found." }, 404);

    const { data: customer, error: customerError } = await admin.from("customers")
      .select("*").eq("id", invoice.customer_id).maybeSingle();
    if (customerError) return json({ error: customerError.message }, 500);
    if (!customer || customer.collector_id !== collector.id) return json({ error: "Customer is not assigned to this collector." }, 403);
    if (customer.whatsapp_opt_out === true) return json({ error: "This customer opted out of WhatsApp messages." }, 409);

    phone = String(customer.phone || "");
    let normalized = phone.replace(/\D/g, "").replace(/^00/, "");
    if (normalized.startsWith("0")) normalized = "961" + normalized.slice(1);
    else if (normalized.length === 8) normalized = "961" + normalized;
    phone = normalized;

    const amount = Number(payment.amount) || 0;
    const remaining = Math.max(0, (Number(invoice.total) || 0) - (Number(invoice.amount_paid) || 0));
    const receipt = String(payment.receipt_number || payment.id || "");
    const date = payment.payment_date ? new Date(payment.payment_date).toLocaleDateString("en-GB") : new Date().toLocaleDateString("en-GB");
    const template = Deno.env.get("PAYMENT_CONFIRMATION_TEMPLATE") ||
      "مرحباً {name}، تم استلام دفعتكم بقيمة {amount}. المبلغ المتبقي عليكم: {remaining}. رقم الإيصال: {receipt}. شكراً لثقتكم بـ FawziNet.";
    message = template
      .replaceAll("{name}", String(customer.name || ""))
      .replaceAll("{amount}", amount.toFixed(2) + " USD")
      .replaceAll("{remaining}", remaining.toFixed(2) + " USD")
      .replaceAll("{receipt}", receipt)
      .replaceAll("{date}", date);
  } else {
    phone = String(body.phone || "");
    message = String(body.message || "").trim();
    phone = phone.replace(/\D/g, "").replace(/^00/, "");
    if (phone.startsWith("0")) phone = "961" + phone.slice(1);
    else if (phone.length === 8) phone = "961" + phone;
  }

  if (!/^\d{10,15}$/.test(phone)) return json({ error: "رقم هاتف المشترك غير صالح أو غير مكتمل." }, 400);
  if (!message || message.length > 4096) return json({ error: "نص الرسالة فارغ أو أطول من الحد المسموح." }, 400);

  let providerUrl = \`https://app.hypersender.com/api/whatsapp/v2/\${INSTANCE_ID}/send-text-safe\`;
  let providerBody: Record<string, unknown> = { chatId: \`\${phone}@c.us\`, text: message, link_preview: false };
  if (body.imageBase64) {
    const match = String(body.imageBase64).match(/^data:image\/png;base64,([A-Za-z0-9+/=]+)$/);
    if (!match) return json({ error: "Invalid receipt image format." }, 400);
    if (match[1].length > 3000000) return json({ error: "Receipt image exceeds the size limit." }, 413);
    const bytes = Uint8Array.from(atob(match[1]), (char) => char.charCodeAt(0));
    const bucket = "whatsapp-receipts-private";
    const headers = { Authorization: \`Bearer \${serviceKey}\`, apikey: serviceKey };
    const createBucket = await fetch(\`\${supabaseUrl}/storage/v1/bucket\`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ id: bucket, name: bucket, public: false, file_size_limit: 2500000, allowed_mime_types: ["image/png"] }),
    });
    if (!createBucket.ok && createBucket.status !== 409) {
      console.error("Private receipt bucket creation failed:", (await createBucket.text()).slice(0, 400));
      return json({ error: "Could not prepare private receipt image storage." }, 502);
    }
    const objectPath = \`receipts/\${crypto.randomUUID()}.png\`;
    const upload = await fetch(\`\${supabaseUrl}/storage/v1/object/\${bucket}/\${objectPath}\`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "image/png", "x-upsert": "false" },
      body: bytes,
    });
    if (!upload.ok) {
      console.error("Receipt image upload failed:", (await upload.text()).slice(0, 400));
      return json({ error: "Could not save receipt image for WhatsApp delivery." }, 502);
    }
    const signed = await fetch(\`\${supabaseUrl}/storage/v1/object/sign/\${bucket}/\${objectPath}\`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ expiresIn: 900 }),
    });
    if (!signed.ok) {
      console.error("Receipt signed URL failed:", (await signed.text()).slice(0, 400));
      return json({ error: "Could not create a temporary receipt image link." }, 502);
    }
    const signedData = await signed.json();
    const signedPath = String(signedData.signedURL || signedData.signedUrl || "");
    if (!signedPath) return json({ error: "No temporary receipt image link was returned." }, 502);
    const imageUrl = signedPath.startsWith("http") ? signedPath : \`\${supabaseUrl}/storage/v1\${signedPath.startsWith("/") ? signedPath : \`/\${signedPath}\`}\`;
    providerUrl = \`https://app.hypersender.com/api/whatsapp/v2/\${INSTANCE_ID}/send-image\`;
    providerBody = { chatId: \`\${phone}@c.us\`, url: imageUrl, caption: message };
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
    return json({ error: "Could not reach Hypersender: " + String(error), provider_status: null }, 502);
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
    queued_request_link: result.queued_request_link || null,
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

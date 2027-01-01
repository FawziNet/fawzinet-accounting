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
  const hypersenderKey = Deno.env.get("HYPERSENDER_API_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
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
  let body: { phone?: string; message?: string; imageBase64?: string; paymentId?: string } = {};
  try { body = await req.json(); } catch { return json({ error: "Invalid JSON" }, 400); }

  let phone = "";
  let message = "";
  if (body.paymentId) {
    // FawziNet collectors may send only a receipt for a payment recorded
    // through collector_record_payment and owned by their active collector account.
    let sourceReceiptHandled = false;
    if (serviceKey) {
      const adminClient = createClient(supabaseUrl, serviceKey, {
        auth: { persistSession: false, autoRefreshToken: false },
      });
      const { data: collector } = await adminClient
        .from("collectors")
        .select("id")
        .eq("auth_user_id", caller.id)
        .eq("is_active", true)
        .maybeSingle();
      if (collector) {
        const { data: sourcePayment } = await callerClient
          .from("payments")
          .select("id, invoice_id, amount, payment_date, method, receipt_number, collector_id")
          .eq("id", body.paymentId)
          .eq("collector_id", collector.id)
          .maybeSingle();
        if (sourcePayment) {
          const { data: invoice, error: invoiceError } = await adminClient
            .from("invoices")
            .select("invoice_number,total,amount_paid,customer_id")
            .eq("id", sourcePayment.invoice_id)
            .maybeSingle();
          if (invoiceError || !invoice) return json({ error: "Could not verify the FawziNet invoice." }, 403);
          const { data: customer, error: customerError } = await adminClient
            .from("customers")
            .select("name,phone")
            .eq("id", invoice.customer_id)
            .maybeSingle();
          if (customerError || !customer) return json({ error: "Could not verify the FawziNet customer." }, 403);
          phone = String(customer.phone || "").replace(/\D/g, "").replace(/^00/, "");
          if (phone.startsWith("0")) phone = "961" + phone.slice(1);
          else if (phone.length === 8) phone = "961" + phone;
          const remaining = Math.max(0, Number(invoice.total || 0) - Number(invoice.amount_paid || 0));
          message = [
            "مرحباً " + customer.name + "،",
            "تم استلام دفعتكم بنجاح.",
            "رقم الفاتورة: " + invoice.invoice_number,
            "رقم الإيصال: " + (sourcePayment.receipt_number || sourcePayment.id),
            "المبلغ المقبوض: $" + Number(sourcePayment.amount).toFixed(2),
            "طريقة الدفع: " + String(sourcePayment.method || "نقداً"),
            "تاريخ القبض: " + String(sourcePayment.payment_date || ""),
            "الرصيد المتبقي على الفاتورة: $" + remaining.toFixed(2),
            "شكراً لكم — FawziNet",
          ].join("\n");
          sourceReceiptHandled = true;
        }
      }
    }

    if (!sourceReceiptHandled) {
      // Retain compatibility with the existing standalone LB payment receipt flow.
      const { data: payment, error: paymentError } = await callerClient
        .from("lb_payments")
        .select("id, owner_id, invoice_id, customer_id, amount, payment_method, paid_at")
        .eq("id", body.paymentId)
        .eq("owner_id", caller.id)
        .maybeSingle();
      if (paymentError || !payment) return json({ error: "Payment receipt not found or not authorized." }, 403);

      const [{ data: customer, error: customerError }, { data: invoice, error: invoiceError }] = await Promise.all([
        callerClient.from("lb_customers").select("name, phone").eq("id", payment.customer_id).eq("owner_id", caller.id).maybeSingle(),
        callerClient.from("lb_invoices").select("invoice_number, amount, paid_amount").eq("id", payment.invoice_id).eq("owner_id", caller.id).maybeSingle(),
      ]);
      if (customerError || invoiceError || !customer || !invoice) {
        return json({ error: "Could not verify the customer and invoice for this receipt." }, 403);
      }
      phone = String(customer.phone || "").replace(/\D/g, "").replace(/^00/, "");
      if (phone.startsWith("0")) phone = "961" + phone.slice(1);
      else if (phone.length === 8) phone = "961" + phone;
      const remaining = Math.max(0, Number(invoice.amount || 0) - Number(invoice.paid_amount || 0));
      const methodLabels: Record<string, string> = { cash: "نقداً", wish_money: "Wish Money", other: "أخرى" };
      message = [
        "مرحباً " + customer.name + "،",
        "تم استلام دفعتكم بنجاح.",
        "رقم الفاتورة: " + invoice.invoice_number,
        "المبلغ المقبوض: $" + Number(payment.amount).toFixed(2),
        "طريقة الدفع: " + (methodLabels[payment.payment_method] || payment.payment_method),
        "تاريخ القبض: " + payment.paid_at,
        "الرصيد المتبقي على الفاتورة: $" + remaining.toFixed(2),
        "شكراً لكم — LB Invoices 🇱🇧",
      ].join("\n");
    }
  } else if (caller.id === ADMIN_USER_ID) {
    // Preserve the existing FawziNet administrator sending behavior.
    phone = String(body.phone || "").replace(/\D/g, "").replace(/^00/, "");
    if (phone.startsWith("0")) phone = "961" + phone.slice(1);
    else if (phone.length === 8) phone = "961" + phone;
    message = String(body.message || "").trim();
  } else {
    return json({ error: "This account can send only payment receipt messages after a recorded LB payment." }, 403);
  }

  if (!/^\d{10,15}$/.test(phone)) return json({ error: "رقم هاتف المشترك غير صالح أو غير مكتمل." }, 400);
  if (!message || message.length > 4096) return json({ error: "نص الرسالة فارغ أو أطول من الحد المسموح." }, 400);

  let providerUrl = `https://app.hypersender.com/api/whatsapp/v2/${INSTANCE_ID}/send-text-safe`;
  let providerBody: Record<string, unknown> = { chatId: `${phone}@c.us`, text: message, link_preview: false };
  if (body.imageBase64) {
    if (!serviceKey) return json({ error: "Image delivery is not configured on the server." }, 503);
    const match = String(body.imageBase64).match(/^data:image\/png;base64,([A-Za-z0-9+/=]+)$/);
    if (!match) return json({ error: "Invalid invoice image format." }, 400);
    if (match[1].length > 3000000) return json({ error: "Invoice image exceeds the size limit." }, 413);
    const bytes = Uint8Array.from(atob(match[1]), (char) => char.charCodeAt(0));
    const bucket = "whatsapp-receipts-private";
    const headers = { Authorization: `Bearer ${serviceKey}`, apikey: serviceKey };
    // The private bucket is provisioned already. Do not recreate it on every send;
    // Supabase may return a conflict/bad-request for an existing bucket.
    const objectPath = `invoices/${crypto.randomUUID()}.png`;
    const upload = await fetch(`${supabaseUrl}/storage/v1/object/${bucket}/${objectPath}`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "image/png", "x-upsert": "false" },
      body: bytes,
    });
    if (!upload.ok) {
      console.error("Invoice image upload failed:", (await upload.text()).slice(0, 400));
      return json({ error: "Could not save invoice image for WhatsApp delivery." }, 502);
    }
    const signed = await fetch(`${supabaseUrl}/storage/v1/object/sign/${bucket}/${objectPath}`, {
      method: "POST",
      headers: { ...headers, "Content-Type": "application/json" },
      body: JSON.stringify({ expiresIn: 900 }),
    });
    if (!signed.ok) {
      console.error("Invoice signed URL failed:", (await signed.text()).slice(0, 400));
      return json({ error: "Could not create a temporary invoice image link." }, 502);
    }
    const signedData = await signed.json();
    const signedPath = String(signedData.signedURL || signedData.signedUrl || "");
    if (!signedPath) return json({ error: "No temporary invoice image link was returned." }, 502);
    const imageUrl = signedPath.startsWith("http") ? signedPath : `${supabaseUrl}/storage/v1${signedPath.startsWith("/") ? signedPath : `/${signedPath}`}`;
    providerUrl = `https://app.hypersender.com/api/whatsapp/v2/${INSTANCE_ID}/send-image`;
    providerBody = { chatId: `${phone}@c.us`, url: imageUrl, caption: message };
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
    note: "Hypersender accepted the request. This does not by itself confirm delivery.",
  });
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

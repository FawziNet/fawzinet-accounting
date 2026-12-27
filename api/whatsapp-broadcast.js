const SUPABASE_URL = process.env.SUPABASE_URL || "https://rkwkbxkqxmzycqprunqd.supabase.co";
const SUPABASE_ANON_KEY = process.env.SUPABASE_ANON_KEY;
const META_ACCESS_TOKEN = process.env.META_WHATSAPP_ACCESS_TOKEN;
const META_PHONE_NUMBER_ID = process.env.META_WHATSAPP_PHONE_NUMBER_ID;
const META_GRAPH_VERSION = process.env.META_GRAPH_VERSION;

module.exports = async function handler(req, res) {
  res.setHeader("Cache-Control", "no-store");
  if (req.method !== "POST") {
    res.setHeader("Allow", "POST");
    return res.status(405).json({ success: false, error: "Method not allowed" });
  }

  const authorization = req.headers.authorization || "";
  const token = authorization.startsWith("Bearer ") ? authorization.slice(7) : "";
  if (!token) return res.status(401).json({ success: false, error: "جلسة الدخول غير موجودة." });
  if (!SUPABASE_ANON_KEY || !META_ACCESS_TOKEN || !META_PHONE_NUMBER_ID || !META_GRAPH_VERSION) {
    return res.status(503).json({
      success: false,
      error: "إعدادات الإرسال غير مكتملة على Vercel: SUPABASE_ANON_KEY وMETA_WHATSAPP_ACCESS_TOKEN وMETA_WHATSAPP_PHONE_NUMBER_ID وMETA_GRAPH_VERSION."
    });
  }

  try {
    const authResponse = await fetch(SUPABASE_URL + "/auth/v1/user", {
      headers: { apikey: SUPABASE_ANON_KEY, Authorization: "Bearer " + token }
    });
    if (!authResponse.ok) return res.status(401).json({ success: false, error: "جلسة الدخول غير صالحة أو انتهت." });

    const body = req.body || {};
    const to = String(body.to || "").replace(/\D/g, "");
    const text = String(body.text || "").trim();
    if (to.length < 8 || to.length > 15 || !text || text.length > 4000) {
      return res.status(400).json({ success: false, error: "رقم الهاتف أو نص الرسالة غير صالح." });
    }

    const graphResponse = await fetch("https://graph.facebook.com/" + META_GRAPH_VERSION + "/" + META_PHONE_NUMBER_ID + "/messages", {
      method: "POST",
      headers: {
        Authorization: "Bearer " + META_ACCESS_TOKEN,
        "Content-Type": "application/json"
      },
      body: JSON.stringify({
        messaging_product: "whatsapp",
        recipient_type: "individual",
        to: to,
        type: "text",
        text: { preview_url: false, body: text }
      })
    });

    const result = await graphResponse.json().catch(() => ({}));
    if (!graphResponse.ok) {
      const detail = (result && result.error && result.error.message) || "Meta API returned HTTP " + graphResponse.status;
      return res.status(graphResponse.status >= 500 ? 502 : 400).json({
        success: false,
        error: detail,
        meta_error_code: result && result.error ? result.error.code || null : null
      });
    }

    return res.status(200).json({
      success: true,
      message_id: result && result.messages && result.messages[0] ? result.messages[0].id || null : null,
      message_status: result && result.messages && result.messages[0] ? result.messages[0].message_status || "accepted" : "accepted"
    });
  } catch (error) {
    return res.status(500).json({ success: false, error: error.message || "تعذّر الاتصال بخدمة الإرسال." });
  }
};

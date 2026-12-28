const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

// FAIL CLOSED until company_memberships, tenant-scoped collector ownership,
// and server-side company-admin authorization are installed and verified.
// The former implementation used a fixed FawziNet UUID allowlist and a
// service-role client without validating that the collector belonged to the
// caller's company. Do not re-enable provisioning with a client-side check.
Deno.serve((req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405 });

  return json({
    error: "Collector account provisioning is temporarily disabled until secure company membership and tenant authorization are configured.",
    code: "TENANT_AUTHORIZATION_NOT_CONFIGURED",
  }, 503);
});

function json(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

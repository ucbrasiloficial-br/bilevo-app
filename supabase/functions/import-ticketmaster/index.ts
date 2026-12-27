import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return json({ error: "Method not allowed" }, 405);

  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return json({ error: "Unauthorized" }, 401);

  const supabaseUrl = Deno.env.get("SUPABASE_URL");
  const anonKey = Deno.env.get("SUPABASE_ANON_KEY");
  const serviceKey = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  const apiKey = Deno.env.get("TICKETMASTER_API_KEY");
  if (!supabaseUrl || !anonKey || !serviceKey || !apiKey) {
    return json({ error: "Backend secrets are not configured" }, 503);
  }

  const userClient = createClient(supabaseUrl, anonKey, {
    global: { headers: { Authorization: authHeader } },
  });
  const { data: userData, error: userError } = await userClient.auth.getUser();
  if (userError || !userData.user) return json({ error: "Unauthorized" }, 401);

  const adminClient = createClient(supabaseUrl, serviceKey);
  const { data: profile } = await adminClient.from("profiles")
    .select("role").eq("id", userData.user.id).maybeSingle();
  if (profile?.role !== "admin") return json({ error: "Admin access required" }, 403);

  let body: { city?: string; page?: number } = {};
  try { body = await req.json(); } catch { /* defaults */ }
  const page = Math.max(0, Math.min(Number(body.page ?? 0), 4));
  const params = new URLSearchParams({
    apikey: apiKey,
    countryCode: "BR",
    size: "100",
    page: String(page),
    sort: "date,asc",
  });
  params.set("city", (body.city?.trim() || "Manaus").slice(0, 80));

  const response = await fetch(`https://app.ticketmaster.com/discovery/v2/events.json?${params}`);
  if (!response.ok) return json({ error: "Event source request failed", sourceStatus: response.status }, 502);
  const payload = await response.json();
  const sourceEvents = payload?._embedded?.events ?? [];

  const rows = sourceEvents.map((event: Record<string, any>) => {
    const venue = event?._embedded?.venues?.[0] ?? {};
    const classification = event?.classifications?.[0] ?? {};
    const date = event?.dates?.start?.dateTime ?? event?.dates?.start?.localDate ?? null;
    return {
      provider: "ticketmaster",
      provider_event_id: String(event.id),
      source_url: event.url ?? null,
      name: String(event.name ?? "Evento sem título").slice(0, 250),
      description: event.info ?? event.pleaseNote ?? null,
      image_url: event.images?.find((i: any) => i.ratio === "16_9" && i.url)?.url ?? event.images?.[0]?.url ?? null,
      category: classification?.segment?.name ?? classification?.genre?.name ?? null,
      venue_name: venue.name ?? null,
      city: venue.city?.name ?? null,
      state_code: venue.state?.stateCode ?? null,
      starts_at: date && String(date).includes("T") ? new Date(date).toISOString() : null,
      currency: "BRL",
      source_payload: event,
      review_status: "pending",
    };
  });

  let imported = 0;
  if (rows.length) {
    const { error } = await adminClient.from("imported_events").upsert(rows, {
      onConflict: "provider,provider_event_id",
      ignoreDuplicates: false,
    });
    if (error) return json({ error: "Could not save imported events" }, 500);
    imported = rows.length;
  }

  return json({
    provider: "Ticketmaster Discovery API",
    country: "BR",
    imported,
    items_seen: sourceEvents.length,
    city: body.city?.trim() || "Manaus",
    page,
    totalPages: payload?.page?.totalPages ?? 0,
    note: "Eventos importados para revisão editorial; nenhum ingresso ou pagamento é criado.",
  });
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

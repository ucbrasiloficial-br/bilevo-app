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

  let body: { cities?: string[]; city?: string; pages?: number } = {};
  try { body = await req.json(); } catch { /* defaults */ }

  const cityStates: Record<string, string> = {
    "Manaus": "AM",
    "Brasília": "DF",
    "São Paulo": "SP",
    "Rio de Janeiro": "RJ",
    "Belo Horizonte": "MG",
    "Fortaleza": "CE",
    "Recife": "PE",
    "Salvador": "BA",
    "Curitiba": "PR",
    "Porto Alegre": "RS",
  };
  const requestedCities = Array.isArray(body.cities) ? body.cities : [body.city ?? "Manaus"];
  const cities = [...new Set(requestedCities
    .map((value) => String(value).trim())
    .filter((value) => Object.hasOwn(cityStates, value)))].slice(0, 10);
  if (!cities.length) return json({ error: "No supported Brazilian cities were supplied." }, 400);

  const requestedPages = Math.max(1, Math.min(Number(body.pages ?? 2), 2));
  let totalSeen = 0;
  let totalImported = 0;
  const byCity: Array<{ city: string; items_seen: number; imported: number }> = [];

  for (const city of cities) {
    let citySeen = 0;
    let cityImported = 0;
    for (let page = 0; page < requestedPages; page++) {
      const params = new URLSearchParams({
        apikey: apiKey,
        countryCode: "BR",
        size: "100",
        page: String(page),
        sort: "date,asc",
      });
      params.set("city", city);
      const response = await fetch(`https://app.ticketmaster.com/discovery/v2/events.json?${params}`);
      if (!response.ok) {
        return json({
          error: "Event source request failed",
          sourceStatus: response.status,
          city,
          items_seen: totalSeen,
          imported: totalImported,
        }, 502);
      }
      const payload = await response.json();
      const sourceEvents = payload?._embedded?.events ?? [];
      citySeen += sourceEvents.length;
      totalSeen += sourceEvents.length;

      const rows = sourceEvents
        .filter((event: Record<string, any>) => {
          const start = event?.dates?.start?.dateTime ?? event?.dates?.start?.localDate;
          return Boolean(event?.id && event?.url && start && !event?.ageRestrictions?.legalAgeEnforced);
        })
        .map((event: Record<string, any>) => {
          const venue = event?._embedded?.venues?.[0] ?? {};
          const classification = event?.classifications?.[0] ?? {};
          const date = event?.dates?.start?.dateTime ?? event?.dates?.start?.localDate;
          return {
            provider: "ticketmaster",
            provider_event_id: String(event.id),
            source_url: event.url,
            name: String(event.name ?? "Evento sem título").slice(0, 250),
            description: event.info ?? event.pleaseNote ?? null,
            image_url: event.images?.find((i: any) => i.ratio === "16_9" && i.url)?.url ?? event.images?.[0]?.url ?? null,
            category: classification?.segment?.name ?? classification?.genre?.name ?? null,
            venue_name: venue.name ?? null,
            city: venue.city?.name ?? city,
            state_code: venue.state?.stateCode ?? cityStates[city],
            starts_at: String(date).includes("T") ? new Date(date).toISOString() : new Date(`${date}T12:00:00Z`).toISOString(),
            currency: "BRL",
            source_payload: { id: event.id, name: event.name, url: event.url, dates: event.dates, venue: venue.name ?? null },
            review_status: "pending",
          };
        });

      if (rows.length) {
        const { data: insertedRows, error } = await adminClient.from("imported_events").upsert(rows, {
          onConflict: "provider,provider_event_id",
          ignoreDuplicates: true,
        }).select("id");
        if (error) return json({ error: "Could not save imported events", city }, 500);
        const insertedCount = insertedRows?.length ?? 0;
        cityImported += insertedCount;
        totalImported += insertedCount;
      }
      if (page + 1 >= Number(payload?.page?.totalPages ?? 0)) break;
      await new Promise((resolve) => setTimeout(resolve, 250));
    }
    byCity.push({ city, items_seen: citySeen, imported: cityImported });
  }

  return json({
    provider: "Ticketmaster Discovery API",
    country: "BR",
    cities,
    imported: totalImported,
    items_seen: totalSeen,
    by_city: byCity,
    note: "Eventos importados para revisão editorial; nenhum ingresso, estoque ou pagamento é criado.",
  });
});

function json(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status,
    headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

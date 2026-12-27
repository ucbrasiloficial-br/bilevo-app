import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const API = "https://saas.mapas.cultura.gov.br/api/event/find";
const MAX_PAGES = 5;
const PAGE_SIZE = 100;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: corsHeaders });
  if (req.method !== "POST") return reply({ error: "Method not allowed" }, 405);

  const authorization = req.headers.get("Authorization");
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  const service = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!authorization || !url || !anon || !service) {
    return reply({ error: "Backend configuration incomplete" }, 503);
  }

  const userClient = createClient(url, anon, {
    global: { headers: { Authorization: authorization } },
  });
  const { data: auth, error: authError } = await userClient.auth.getUser();
  if (authError || !auth.user) return reply({ error: "Unauthorized" }, 401);

  // Read the caller's own profile with their JWT. The profiles RLS policy
  // explicitly allows users to read their own row, avoiding reliance on a
  // service-role secret name that may differ between Supabase project setups.
  const { data: profile, error: profileError } = await userClient.from("profiles")
    .select("role").eq("id", auth.user.id).maybeSingle();
  if (profileError) {
    return reply({ error: "Could not verify administrator profile", detail: profileError.message }, 403);
  }
  if (profile?.role !== "admin") {
    return reply({ error: "Admin access required", detected_role: profile?.role ?? "profile_not_found" }, 403);
  }
  const db = createClient(url, service);

  const now = new Date();
  const from = now.toISOString().slice(0, 10);
  const untilDate = new Date(now.getTime() + 180 * 86400000);
  const until = untilDate.toISOString().slice(0, 10);
  let seen = 0;
  const rows: Record<string, unknown>[] = [];

  try {
    for (let page = 1; page <= MAX_PAGES; page++) {
      const query = new URLSearchParams({
        "@type": "json",
        "@select": "id,name,shortDescription,longDescription,terms,status,occurrences.{id,_startsOn,_endsOn,_startsAt,_endsAt,space.{name,location},rule}",
        "@limit": String(PAGE_SIZE),
        "@page": String(page),
        "@order": "updateTimestamp DESC",
        "status": "EQ(1)",
      });
      const response = await fetch(API + "?" + query.toString(), {
        headers: { "Accept": "application/json" },
        signal: AbortSignal.timeout(15000),
      });
      const contentType = response.headers.get("content-type") ?? "";
      const responseText = await response.text();
      if (!response.ok) {
        throw new Error("Mapa da Cultura respondeu HTTP " + response.status + " (" + contentType + "): " + responseText.slice(0, 180));
      }
      if (!contentType.toLowerCase().includes("json") && !responseText.trim().startsWith("[") && !responseText.trim().startsWith("{")) {
        throw new Error("O endereço oficial do Mapa da Cultura retornou HTML em vez de JSON. HTTP " + response.status + ", tipo " + contentType + ", resposta: " + responseText.slice(0, 120).replace(/\\s+/g, " "));
      }
      let data: unknown;
      try { data = JSON.parse(responseText); }
      catch { throw new Error("Resposta inválida do Mapa da Cultura: " + responseText.slice(0, 160)); }
      if (!Array.isArray(data)) throw new Error("Resposta da API cultural não está no formato de lista JSON.");
      seen += data.length;
      for (const event of data) {
        if (!event || typeof event !== "object") continue;
        const occurrences = Array.isArray(event.occurrences) ? event.occurrences : [];
        for (const occurrence of occurrences) {
          if (!occurrence || typeof occurrence !== "object") continue;
          const space = occurrence.space && typeof occurrence.space === "object" ? occurrence.space : {};
          const locationText = JSON.stringify(space);
          if (!isManausLocation(space)) continue;

          const startsAt = parseOccurrenceDate(occurrence, "_startsOn", "_startsAt");
          if (!startsAt || startsAt.getTime() < now.getTime() - 86400000 || startsAt > untilDate) continue;
          const endsAt = parseOccurrenceDate(occurrence, "_endsOn", "_endsAt");
          const id = String(event.id ?? "");
          const occurrenceId = String(occurrence.id ?? startsAt.toISOString());
          if (!id) continue;

          const title = clean(event.name, 250);
          if (!title) continue;
          const venue = clean(space.name, 250) || "Local a confirmar";
          const description = clean(event.shortDescription ?? event.longDescription, 5000);
          const terms = event.terms && typeof event.terms === "object" ? event.terms : {};
          const category = clean(JSON.stringify(terms), 100).replace(/[{}"\[\]]/g, "") || "CULTURA";
          const dateLabel = new Intl.DateTimeFormat("pt-BR", {
            dateStyle: "medium", timeStyle: "short", timeZone: "America/Manaus",
          }).format(startsAt);

          rows.push({
            source_key: "mapa-cultura-manaus-" + id + "-" + occurrenceId,
            source_name: "Mapa da Cultura — Ministério da Cultura",
            source_url: "https://mapa.cultura.gov.br/evento/" + encodeURIComponent(id) + "/",
            title,
            description: description || "Evento cultural publicado no Mapa da Cultura. Consulte a fonte original para confirmar detalhes.",
            category,
            venue_name: venue,
            city: "Manaus",
            state_code: "AM",
            starts_at: startsAt.toISOString(),
            ends_at: endsAt?.toISOString() ?? null,
            date_label: dateLabel,
            entry_type: "unknown",
            ticket_status: "not_applicable",
            ticket_note: "Classificação etária, entrada e disponibilidade não foram confirmadas pelo BILEVO. Consulte a fonte oficial antes de comparecer.",
            active: true,
            last_verified_at: now.toISOString(),
            updated_at: now.toISOString(),
          });
        }
      }
      if (data.length < PAGE_SIZE) break;
    }

    const unique = [...new Map(rows.map((row) => [row.source_key, row])).values()];
    let inserted = 0;
    for (let i = 0; i < unique.length; i += 100) {
      const batch = unique.slice(i, i + 100);
      const { data, error } = await db.from("public_event_discoveries")
        .upsert(batch, { onConflict: "source_key", ignoreDuplicates: false })
        .select("id");
      if (error) throw new Error("Falha ao salvar eventos: " + error.message);
      inserted += data?.length ?? 0;
    }

    return reply({
      status: "completed",
      source: "Mapa da Cultura",
      items_seen: seen,
      items_matching: unique.length,
      items_saved: inserted,
      note: "Eventos publicados na fonte e localizados em Manaus são adicionados à agenda informativa. Classificação etária, entrada e disponibilidade precisam ser confirmadas na fonte. Nenhum ingresso ou venda é criado.",
    });
  } catch (error) {
    const message = error instanceof Error ? error.message : "Falha inesperada na sincronização.";
    return reply({ status: "failed", error: message.slice(0, 400), items_seen: seen }, 502);
  }
});

function clean(value: unknown, max: number): string {
  if (typeof value !== "string" && typeof value !== "number") return "";
  return String(value).replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}

function parseOccurrenceDate(occurrence: Record<string, unknown>, dateKey: string, timeKey: string): Date | null {
  const date = clean(occurrence[dateKey], 30);
  if (!date) return null;
  const time = clean(occurrence[timeKey], 20);
  const parsed = new Date(time ? date + "T" + time + "-04:00" : date + "T00:00:00-04:00");
  return Number.isNaN(parsed.getTime()) ? null : parsed;
}

function isManausLocation(space: Record<string, unknown>): boolean {
  const text = JSON.stringify(space).toLowerCase();
  if (text.includes("manaus") || text.includes("amazonas")) return true;
  const loc = space.location && typeof space.location === "object"
    ? space.location as Record<string, unknown> : {};
  const lat = Number(loc.latitude ?? loc.lat);
  const lon = Number(loc.longitude ?? loc.lng ?? loc.lon);
  // Approximate metropolitan Manaus bounding box; avoids treating all Brazil
  // records as Manaus when the API only provides coordinates.
  return Number.isFinite(lat) && Number.isFinite(lon)
    && lat >= -3.8 && lat <= -2.2 && lon >= -60.8 && lon <= -59.2;
}


  const values: string[] = [];
  const walk = (value: unknown, key = "") => {
    if (!value || typeof value !== "object") return;
    for (const [childKey, childValue] of Object.entries(value as Record<string, unknown>)) {
      if (/classif|faixa.?etaria|age.?rating/i.test(childKey)) {
        values.push(typeof childValue === "string" ? childValue : JSON.stringify(childValue));
      } else if (childValue && typeof childValue === "object") {
        walk(childValue, childKey);
      }
    }
  };
  walk(event);
  if (!values.length) return false;
  return values.every((value) => /^(livre|classifica[cç][aã]o\s*livre|L)$/i.test(value.trim()));
}

function reply(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

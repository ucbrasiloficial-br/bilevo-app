import { createClient } from "https://esm.sh/@supabase/supabase-js@2";

const corsHeaders = {
  "Access-Control-Allow-Origin": Deno.env.get("APP_ORIGIN") ?? "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const MAX_BYTES = 1_500_000;
const MAX_ITEMS = 100;
const TIMEOUT_MS = 12_000;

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

  const db = createClient(url, service);
  const { data: profile } = await db.from("profiles")
    .select("role").eq("id", auth.user.id).maybeSingle();
  if (profile?.role !== "admin") return reply({ error: "Admin access required" }, 403);

  let sourceId = "";
  try {
    const body = await req.json();
    sourceId = typeof body?.source_id === "string" ? body.source_id : "";
  } catch { return reply({ error: "Expected JSON body with source_id" }, 400); }
  if (!/^[0-9a-f-]{36}$/i.test(sourceId)) return reply({ error: "Invalid source_id" }, 400);

  const { data: source, error: sourceError } = await db.from("event_sources")
    .select("id,name,source_type,feed_url,city,state_code,enabled,requires_review")
    .eq("id", sourceId).maybeSingle();
  if (sourceError || !source) return reply({ error: "Source not found" }, 404);
  if (!source.enabled) return reply({ error: "Enable and validate the source before importing" }, 409);
  if (source.source_type === "manual") return reply({ error: "Manual sources cannot be fetched" }, 400);

  const { data: run, error: runError } = await db.from("event_import_runs")
    .insert({ source_id: source.id, status: "started" }).select("id").single();
  if (runError || !run) return reply({ error: "Could not create import log" }, 500);

  let seen = 0;
  let added = 0;
  try {
    const feedUrl = new URL(source.feed_url);
    await assertPublicHttpsUrl(feedUrl);
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), TIMEOUT_MS);
    let response: Response;
    try {
      response = await fetch(feedUrl, {
        method: "GET",
        redirect: "manual",
        signal: controller.signal,
        headers: { "Accept": "application/rss+xml, application/atom+xml, application/xml, text/xml, application/json" },
      });
    } finally { clearTimeout(timeout); }

    if (response.status >= 300 && response.status < 400) {
      throw new Error("Redirects are blocked; register the final HTTPS feed URL.");
    }
    if (!response.ok) throw new Error("Feed returned HTTP " + response.status);
    const declaredLength = Number(response.headers.get("content-length") ?? "0");
    if (declaredLength > MAX_BYTES) throw new Error("Feed exceeds the 1.5 MB limit.");
    const raw = await response.text();
    if (new TextEncoder().encode(raw).length > MAX_BYTES) throw new Error("Feed exceeds the 1.5 MB limit.");

    const items = source.source_type === "json_api"
      ? parseJsonFeed(raw)
      : parseXmlFeed(raw, source.source_type);
    seen = items.length;
    const rows = items.slice(0, MAX_ITEMS).map((item, index) => normalizeItem(item, source, index))
      .filter((row) => row !== null);

    if (rows.length) {
      const { data, error } = await db.from("imported_events").upsert(rows, {
        onConflict: "provider,provider_event_id",
        ignoreDuplicates: true,
      }).select("id");
      if (error) throw new Error("Database import failed: " + error.message);
      added = data?.length ?? 0;
    }

    await db.from("event_sources").update({
      last_synced_at: new Date().toISOString(),
      last_sync_status: "completed",
    }).eq("id", source.id);
    await db.from("event_import_runs").update({
      status: "completed", items_seen: seen, items_added: added,
      items_updated: 0, finished_at: new Date().toISOString(),
    }).eq("id", run.id);

    return reply({
      status: "completed", source: source.name, items_seen: seen,
      items_added: added, items_updated: 0,
      note: "All imported records remain pending review. No ticket inventory or sales are created.",
    });
  } catch (error) {
    const message = safeError(error);
    await db.from("event_sources").update({
      last_synced_at: new Date().toISOString(),
      last_sync_status: "failed",
    }).eq("id", source.id);
    await db.from("event_import_runs").update({
      status: "failed", items_seen: seen, items_added: added,
      error_message: message.slice(0, 500), finished_at: new Date().toISOString(),
    }).eq("id", run.id);
    return reply({ status: "failed", error: message }, 502);
  }
});

function parseJsonFeed(raw: string): Record<string, unknown>[] {
  const parsed = JSON.parse(raw);
  const list = Array.isArray(parsed) ? parsed
    : Array.isArray(parsed?.events) ? parsed.events
    : Array.isArray(parsed?.items) ? parsed.items
    : Array.isArray(parsed?.data) ? parsed.data : null;
  if (!list) throw new Error("JSON feed must be an array or contain events, items, or data.");
  return list.slice(0, MAX_ITEMS).filter((x) => x && typeof x === "object");
}

function parseXmlFeed(raw: string, type: string): Record<string, unknown>[] {
  const doc = new DOMParser().parseFromString(raw, "text/xml");
  if (!doc || doc.querySelector("parsererror")) throw new Error("Invalid XML feed.");
  const nodes = type === "atom"
    ? Array.from(doc.getElementsByTagName("entry"))
    : Array.from(doc.getElementsByTagName("item"));
  return nodes.slice(0, MAX_ITEMS).map((node) => {
    const value = (name: string) => node.getElementsByTagName(name)[0]?.textContent?.trim() ?? "";
    const linkNode = node.getElementsByTagName("link")[0];
    const link = linkNode?.textContent?.trim() || linkNode?.getAttribute("href") || "";
    return {
      id: value("guid") || value("id"),
      title: value("title"),
      description: value("description") || value("summary") || value("content"),
      url: link,
      date: value("pubDate") || value("published") || value("updated") || value("date"),
      category: value("category"),
    };
  });
}

function normalizeItem(item: Record<string, unknown>, source: Record<string, any>, index: number) {
  const title = textValue(item.title ?? item.name, 250);
  if (!title) return null;
  const link = safeExternalUrl(item.url ?? item.link);
  const externalId = textValue(item.id ?? item.guid ?? link, 300);
  if (!externalId) return null;
  const rawDate = item.date ?? item.starts_at ?? item.startDate ?? item.start_time;
  const parsedDate = rawDate ? new Date(String(rawDate)) : null;
  const startsAt = parsedDate && !Number.isNaN(parsedDate.getTime())
    ? parsedDate.toISOString() : null;
  return {
    provider: "feed:" + source.id,
    provider_event_id: externalId,
    source_url: link,
    name: title,
    description: textValue(item.description ?? item.summary, 5000) || null,
    image_url: safeExternalUrl(item.image ?? item.image_url),
    category: textValue(item.category, 100) || null,
    venue_name: textValue(item.venue ?? item.venue_name, 250) || null,
    city: textValue(item.city ?? source.city, 100) || null,
    state_code: textValue(item.state_code ?? source.state_code, 2).toUpperCase() || null,
    starts_at: startsAt,
    currency: "BRL",
    source_payload: { title, source_index: index, source_type: source.source_type },
    review_status: "pending",
  };
}

function textValue(value: unknown, max: number): string {
  if (typeof value !== "string" && typeof value !== "number") return "";
  return String(value).replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}
function safeExternalUrl(value: unknown): string | null {
  if (typeof value !== "string" || !value.trim()) return null;
  try {
    const u = new URL(value.trim());
    return u.protocol === "https:" && !u.username && !u.password ? u.toString() : null;
  } catch { return null; }
}
async function assertPublicHttpsUrl(url: URL) {
  if (url.protocol !== "https:" || url.username || url.password || url.port && url.port !== "443") {
    throw new Error("Only public HTTPS URLs on the standard port are accepted.");
  }
  const host = url.hostname.toLowerCase().replace(/^\[|\]$/g, "");
  if (host === "localhost" || host.endsWith(".localhost") || host.endsWith(".local") ||
      host.endsWith(".internal") || host.endsWith(".localhost.localdomain") ||
      /^\d{1,3}(\.\d{1,3}){3}$/.test(host) || host.includes(":")) {
    throw new Error("Private or literal IP hosts are not accepted.");
  }
  let addresses: string[] = [];
  try {
    const a = await Deno.resolveDns(host, "A");
    addresses.push(...a);
  } catch { /* Some public hosts have no A record. */ }
  try {
    const aaaa = await Deno.resolveDns(host, "AAAA");
    addresses.push(...aaaa);
  } catch { /* Some public hosts have no AAAA record. */ }
  if (!addresses.length || addresses.some(isPrivateAddress)) {
    throw new Error("Host could not be verified as a public internet address.");
  }
}
function isPrivateAddress(value: string): boolean {
  const ip = value.toLowerCase();
  if (ip.includes(":")) {
    return ip === "::1" || ip === "::" || ip.startsWith("fc") ||
      ip.startsWith("fd") || ip.startsWith("fe80:") || ip.startsWith("::ffff:127.");
  }
  const p = ip.split(".").map(Number);
  if (p.length !== 4 || p.some((n) => !Number.isInteger(n) || n < 0 || n > 255)) return true;
  return p[0] === 10 || p[0] === 127 || p[0] === 0 ||
    (p[0] === 169 && p[1] === 254) || (p[0] === 172 && p[1] >= 16 && p[1] <= 31) ||
    (p[0] === 192 && p[1] === 168) || (p[0] === 100 && p[1] >= 64 && p[1] <= 127);
}
function safeError(error: unknown): string {
  const message = error instanceof Error ? error.message : "Unexpected import error.";
  return message.replace(/https?:\/\/[^\s]+/g, "[feed URL]").slice(0, 500);
}
function reply(data: unknown, status = 200) {
  return new Response(JSON.stringify(data), {
    status, headers: { ...corsHeaders, "Content-Type": "application/json" },
  });
}

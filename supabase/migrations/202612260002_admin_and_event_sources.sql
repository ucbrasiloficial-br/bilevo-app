-- BILEVO administration and event-source foundation.
-- Apply after 202612250001_bilevo_core.sql and 202612260001_public_event_discoveries.sql.
-- Public discovery is informational only; it is not ticket inventory.

-- PostgREST requires SQL privileges in addition to RLS policies.
grant select on table public.public_event_discoveries to anon, authenticated;
grant insert, update, delete on table public.public_event_discoveries to authenticated;

-- Core app permissions. RLS policies in the core migration remain the access boundary.
grant select, update on table public.profiles to authenticated;
grant select, insert, update on table public.organizers to authenticated;
grant select, insert, update, delete on table public.events to authenticated;
grant select, insert, update, delete on table public.ticket_types to authenticated;
grant select on table public.orders, public.order_items, public.tickets, public.organizer_payouts to authenticated;
grant select, insert, update on table public.imported_events to authenticated;

-- Explicitly keep public discovery read-only for visitors.
revoke insert, update, delete on table public.public_event_discoveries from anon;

-- Source registry lets an administrator enable/disable trusted public feeds.
-- Actual importing must run server-side; never put provider secrets in the mobile app.
create table if not exists public.event_sources (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  source_type text not null check (source_type in ('rss','atom','json_api','manual')),
  feed_url text not null,
  city text,
  state_code text,
  enabled boolean not null default false,
  requires_review boolean not null default true,
  last_synced_at timestamptz,
  last_sync_status text,
  created_by uuid references public.profiles(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.event_import_runs (
  id uuid primary key default gen_random_uuid(),
  source_id uuid references public.event_sources(id) on delete set null,
  status text not null check (status in ('started','completed','failed')),
  items_seen integer not null default 0 check (items_seen >= 0),
  items_added integer not null default 0 check (items_added >= 0),
  items_updated integer not null default 0 check (items_updated >= 0),
  error_message text,
  started_at timestamptz not null default now(),
  finished_at timestamptz
);

create index if not exists event_sources_enabled_idx on public.event_sources(enabled);
create index if not exists event_import_runs_started_idx on public.event_import_runs(started_at desc);

alter table public.event_sources enable row level security;
alter table public.event_import_runs enable row level security;

drop policy if exists "admins manage event sources" on public.event_sources;
create policy "admins manage event sources" on public.event_sources
  for all using (public.is_admin()) with check (public.is_admin());

drop policy if exists "admins read import runs" on public.event_import_runs;
create policy "admins read import runs" on public.event_import_runs
  for select using (public.is_admin());

grant select, insert, update, delete on table public.event_sources to authenticated;
grant select on table public.event_import_runs to authenticated;

-- Do not grant client-side write access to import logs, orders, tickets,
-- inventory, payment state, or payouts. Trusted server functions own those flows.
revoke insert, update, delete on table public.event_import_runs from anon, authenticated;
revoke insert, update, delete on table public.orders, public.order_items, public.tickets, public.organizer_payouts from anon, authenticated;

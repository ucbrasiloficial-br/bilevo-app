-- Persistent favorites for BILEVO and external discovery events.
begin;

create table if not exists public.event_favorites (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  event_id uuid references public.events(id) on delete cascade,
  source_url text,
  event_title text not null,
  city text,
  category text,
  date_label text,
  created_at timestamptz not null default now(),
  constraint event_favorites_target_required
    check ((event_id is not null) <> (source_url is not null))
);

create unique index if not exists event_favorites_user_event_uidx
  on public.event_favorites(user_id,event_id)
  where event_id is not null;

create unique index if not exists event_favorites_user_source_uidx
  on public.event_favorites(user_id,source_url)
  where source_url is not null;

create index if not exists event_favorites_user_created_idx
  on public.event_favorites(user_id,created_at desc);

alter table public.event_favorites enable row level security;

drop policy if exists "users read own event favorites" on public.event_favorites;
create policy "users read own event favorites"
  on public.event_favorites for select
  to authenticated
  using (user_id = auth.uid());

drop policy if exists "users add own event favorites" on public.event_favorites;
create policy "users add own event favorites"
  on public.event_favorites for insert
  to authenticated
  with check (user_id = auth.uid());

drop policy if exists "users delete own event favorites" on public.event_favorites;
create policy "users delete own event favorites"
  on public.event_favorites for delete
  to authenticated
  using (user_id = auth.uid());

revoke all on public.event_favorites from anon;
grant select, insert, delete on public.event_favorites to authenticated;

commit;

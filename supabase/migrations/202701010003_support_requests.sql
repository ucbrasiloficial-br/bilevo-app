-- BILEVO: central de atendimento e suporte
create table if not exists public.support_requests (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  category text not null default 'Outro',
  subject text not null,
  message text not null,
  status text not null default 'open'
    check (status in ('open', 'in_progress', 'answered', 'closed')),
  admin_reply text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint support_requests_subject_length check (char_length(btrim(subject)) between 4 and 100),
  constraint support_requests_message_length check (char_length(btrim(message)) between 12 and 2000)
);

create index if not exists support_requests_user_created_idx
  on public.support_requests (user_id, created_at desc);
create index if not exists support_requests_status_created_idx
  on public.support_requests (status, created_at desc);

alter table public.support_requests enable row level security;

drop policy if exists support_requests_select_own_or_admin on public.support_requests;
create policy support_requests_select_own_or_admin
  on public.support_requests for select to authenticated
  using (user_id = auth.uid() or public.is_admin());

drop policy if exists support_requests_insert_own on public.support_requests;
create policy support_requests_insert_own
  on public.support_requests for insert to authenticated
  with check (user_id = auth.uid() and status = 'open' and admin_reply is null);

drop policy if exists support_requests_update_admin on public.support_requests;
create policy support_requests_update_admin
  on public.support_requests for update to authenticated
  using (public.is_admin())
  with check (public.is_admin());

revoke all on public.support_requests from anon;
revoke all on public.support_requests from authenticated;
grant select, insert on public.support_requests to authenticated;
grant update (status, admin_reply, updated_at) on public.support_requests to authenticated;

create or replace function public.bilevo_support_set_updated_at()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

drop trigger if exists bilevo_support_updated_at on public.support_requests;
create trigger bilevo_support_updated_at
before update on public.support_requests
for each row execute function public.bilevo_support_set_updated_at();

revoke all on function public.bilevo_support_set_updated_at() from public, anon, authenticated;
grant execute on function public.bilevo_support_set_updated_at() to service_role;

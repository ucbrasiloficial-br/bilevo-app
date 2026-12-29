-- BILEVO: enforce organizer ownership for every ticket-lot write.
begin;

-- Remove broad table privileges and re-grant only the columns required by the app.
revoke insert, update, delete on table public.ticket_types from public, anon, authenticated;
grant select on table public.ticket_types to anon, authenticated;

grant insert (
  event_id, name, description, price_cents, service_fee_cents,
  quantity_total, sales_start, sales_end, active, ticket_code,
  ticket_kind, min_per_order, max_per_order, sort_order, lot_label, is_hidden
) on public.ticket_types to authenticated;

grant update (
  name, description, price_cents, service_fee_cents, quantity_total,
  sales_start, sales_end, active, ticket_code, ticket_kind,
  min_per_order, max_per_order, sort_order, lot_label, is_hidden
) on public.ticket_types to authenticated;

grant delete on table public.ticket_types to authenticated;

drop policy if exists "organizer creates ticket types" on public.ticket_types;
create policy "organizer creates ticket types"
on public.ticket_types for insert to authenticated
with check (
  public.is_admin()
  or exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id = ticket_types.event_id
      and o.owner_id = auth.uid()
  )
);

drop policy if exists "admin updates ticket inventory" on public.ticket_types;
drop policy if exists "organizer updates own ticket types" on public.ticket_types;
create policy "organizer updates own ticket types"
on public.ticket_types for update to authenticated
using (
  public.is_admin()
  or exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id = ticket_types.event_id
      and o.owner_id = auth.uid()
  )
)
with check (
  public.is_admin()
  or exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id = ticket_types.event_id
      and o.owner_id = auth.uid()
  )
);

drop policy if exists "organizer deletes own ticket types" on public.ticket_types;
create policy "organizer deletes own ticket types"
on public.ticket_types for delete to authenticated
using (
  public.is_admin()
  or exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id = ticket_types.event_id
      and o.owner_id = auth.uid()
  )
);

-- Protect sales toggles even when called through a SECURITY DEFINER RPC.
create or replace function public.bilevo_guard_event_sales_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if auth.uid() is not null
     and not public.is_admin()
     and not exists (
       select 1
       from public.organizers o
       where o.id = new.organizer_id
         and o.owner_id = auth.uid()
     ) then
    raise exception 'Você não tem permissão para gerenciar as vendas deste evento.'
      using errcode = '42501';
  end if;
  return new;
end;
$$;

drop trigger if exists bilevo_guard_event_sales_owner on public.events;
create trigger bilevo_guard_event_sales_owner
before update of ticket_sales_enabled on public.events
for each row execute function public.bilevo_guard_event_sales_owner();

commit;

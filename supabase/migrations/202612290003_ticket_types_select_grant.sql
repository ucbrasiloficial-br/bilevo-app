-- BILEVO: allow public ticket reads and organizer access to own draft lots.
begin;

grant select on table public.ticket_types to anon, authenticated;
grant insert on table public.ticket_types to authenticated;

drop policy if exists "organizer reads own ticket types" on public.ticket_types;
create policy "organizer reads own ticket types"
on public.ticket_types
for select
to authenticated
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

commit;

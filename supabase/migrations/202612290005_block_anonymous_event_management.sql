-- BILEVO: close all anonymous write paths for events, organizers and ticket lots.
-- RLS remains the authorization boundary for authenticated users.
begin;

-- Anonymous visitors may read public event data only; they cannot mutate event ownership,
-- event details, organizer profiles or ticket inventory.
revoke insert, update, delete, truncate, references, trigger
on table public.events, public.organizers, public.ticket_types
from public, anon;

-- Authenticated users receive only the operations governed by the RLS policies.
grant select on table public.events, public.organizers, public.ticket_types
to anon, authenticated;

grant insert on table public.organizers to authenticated;
grant update (legal_name, display_name, tax_id, contact_email)
on table public.organizers to authenticated;

grant insert (
  organizer_id, imported_event_id, title, description, category, image_url,
  venue_name, address, city, state_code, starts_at, ends_at, status,
  sales_start, sales_end, terms_url, authorization_reference,
  authorization_confirmed_at, currency, ticket_sales_enabled, age_rating,
  event_timezone
) on public.events to authenticated;

grant update (
  title, description, category, image_url, venue_name, address, city, state_code,
  starts_at, ends_at, status, sales_start, sales_end, terms_url,
  authorization_reference, authorization_confirmed_at, currency,
  ticket_sales_enabled, age_rating, event_timezone
) on public.events to authenticated;

grant delete on public.events to authenticated;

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

grant delete on public.ticket_types to authenticated;

-- Ensure public role cannot invoke the event sales mutation RPC.
do $$
begin
  if to_regprocedure('public.bilevo_set_event_sales_enabled(uuid,boolean)') is not null then
    execute 'revoke all on function public.bilevo_set_event_sales_enabled(uuid, boolean) from public, anon';
    execute 'grant execute on function public.bilevo_set_event_sales_enabled(uuid, boolean) to authenticated';
  end if;
end;
$$;

-- Trigger must reject anon requests (auth.uid() is NULL for both anon and service_role).
create or replace function public.bilevo_guard_event_sales_owner()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if coalesce(auth.role(), 'anon') <> 'service_role'
     and (
       auth.uid() is null
       or (
         not public.is_admin()
         and not exists (
           select 1
           from public.organizers o
           where o.id = new.organizer_id
             and o.owner_id = auth.uid()
         )
       )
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

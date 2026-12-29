-- BILEVO: release expired inventory reservations and throttle public agenda sync.
begin;

create or replace function public.bilevo_expire_pending_orders(p_order_id uuid default null)
returns integer
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order record;
  v_item record;
  v_expired integer := 0;
begin
  -- orders.expires_at is set to 20 minutes in the original checkout migration;
  -- Mercado Pago Pix expires at 30 minutes. The extra 10-minute grace avoids
  -- releasing inventory while a valid Pix is still payable.
  for v_order in
    select id
    from public.orders
    where status = 'pending'
      and expires_at <= now() - interval '10 minutes'
      and (p_order_id is null or id = p_order_id)
    order by expires_at, id
    for update skip locked
  loop
    for v_item in
      select ticket_type_id, sum(quantity)::integer as quantity
      from public.order_items
      where order_id = v_order.id
      group by ticket_type_id
      order by ticket_type_id
    loop
      update public.ticket_types
      set quantity_reserved = greatest(0, quantity_reserved - v_item.quantity)
      where id = v_item.ticket_type_id;
    end loop;

    update public.orders
    set status = 'expired'
    where id = v_order.id and status = 'pending';
    if found then v_expired := v_expired + 1; end if;
  end loop;

  return v_expired;
end;
$$;

revoke all on function public.bilevo_expire_pending_orders(uuid) from public, anon, authenticated;
grant execute on function public.bilevo_expire_pending_orders(uuid) to service_role;

create table if not exists public.public_event_sync_control (
  id smallint primary key check (id = 1),
  last_started_at timestamptz not null default 'epoch'
);
insert into public.public_event_sync_control(id, last_started_at)
values (1, 'epoch')
on conflict (id) do nothing;
alter table public.public_event_sync_control enable row level security;
revoke all on public.public_event_sync_control from public, anon, authenticated;

create or replace function public.bilevo_claim_public_event_sync(p_cooldown_seconds integer default 900)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_updated integer;
  v_cooldown integer := greatest(60, least(coalesce(p_cooldown_seconds, 900), 3600));
begin
  update public.public_event_sync_control
  set last_started_at = now()
  where id = 1
    and last_started_at <= now() - make_interval(secs => v_cooldown);
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;

revoke all on function public.bilevo_claim_public_event_sync(integer) from public, anon, authenticated;
grant execute on function public.bilevo_claim_public_event_sync(integer) to service_role;


create table if not exists public.inventory_reconcile_control (
  id smallint primary key check (id = 1),
  last_started_at timestamptz not null default 'epoch'
);
insert into public.inventory_reconcile_control(id, last_started_at)
values (1, 'epoch')
on conflict (id) do nothing;
alter table public.inventory_reconcile_control enable row level security;
revoke all on public.inventory_reconcile_control from public, anon, authenticated;

create or replace function public.bilevo_claim_inventory_reconcile(p_cooldown_seconds integer default 60)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_updated integer;
  v_cooldown integer := greatest(15, least(coalesce(p_cooldown_seconds, 60), 600));
begin
  update public.inventory_reconcile_control
  set last_started_at = now()
  where id = 1
    and last_started_at <= now() - make_interval(secs => v_cooldown);
  get diagnostics v_updated = row_count;
  return v_updated = 1;
end;
$$;
revoke all on function public.bilevo_claim_inventory_reconcile(integer) from public, anon, authenticated;
grant execute on function public.bilevo_claim_inventory_reconcile(integer) to service_role;

commit;

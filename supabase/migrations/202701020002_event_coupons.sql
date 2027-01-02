-- BILEVO: event coupons and server-side checkout discounts.
begin;

create table if not exists public.event_coupons (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  organizer_id uuid not null references public.organizers(id) on delete cascade,
  code text not null,
  discount_type text not null check (discount_type in ('percent','fixed')),
  discount_value integer not null check (discount_value > 0),
  max_uses integer check (max_uses is null or max_uses > 0),
  uses_count integer not null default 0 check (uses_count >= 0),
  starts_at timestamptz,
  expires_at timestamptz,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint event_coupon_percent_valid check (discount_type <> 'percent' or discount_value <= 100),
  constraint event_coupon_dates_valid check (expires_at is null or starts_at is null or expires_at > starts_at),
  constraint event_coupon_code_normalized check (code = upper(trim(code))),
  unique(event_id, code)
);

alter table public.orders
  add column if not exists coupon_id uuid references public.event_coupons(id),
  add column if not exists coupon_code text,
  add column if not exists discount_cents integer not null default 0
    check (discount_cents >= 0);

create index if not exists event_coupons_organizer_idx
  on public.event_coupons(organizer_id, event_id, active);

alter table public.event_coupons enable row level security;

drop policy if exists "organizers read own event coupons" on public.event_coupons;
create policy "organizers read own event coupons"
on public.event_coupons for select to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.organizers o
    where o.id = organizer_id and o.owner_id = auth.uid()
  )
);

drop policy if exists "organizers create own event coupons" on public.event_coupons;
create policy "organizers create own event coupons"
on public.event_coupons for insert to authenticated
with check (
  exists (
    select 1 from public.organizers o
    join public.events e on e.organizer_id = o.id
    where o.id = organizer_id
      and o.owner_id = auth.uid()
      and e.id = event_id
      and o.verification_status = 'approved'
  )
  or public.is_admin()
);

drop policy if exists "organizers update own event coupons" on public.event_coupons;
create policy "organizers update own event coupons"
on public.event_coupons for update to authenticated
using (
  public.is_admin()
  or exists (
    select 1 from public.organizers o
    where o.id = organizer_id and o.owner_id = auth.uid()
  )
)
with check (
  public.is_admin()
  or exists (
    select 1 from public.organizers o
    join public.events e on e.organizer_id = o.id
    where o.id = organizer_id and o.owner_id = auth.uid()
      and e.id = event_id
  )
);

grant select, insert, update on public.event_coupons to authenticated;
revoke delete on public.event_coupons from anon, authenticated;

-- Called only by the trusted checkout Edge Function. The original atomic
-- reservation and inventory locks are preserved; coupon validation and order
-- repricing happen in the same database transaction.
drop function if exists public.bilevo_reserve_order_with_coupon(uuid, jsonb, text, text);
create or replace function public.bilevo_reserve_order_with_coupon(
  p_customer_id uuid,
  p_items jsonb,
  p_idempotency_key text,
  p_coupon_code text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order jsonb;
  v_order_id uuid;
  v_coupon public.event_coupons%rowtype;
  v_event_id uuid;
  v_subtotal integer;
  v_fees integer;
  v_discount integer := 0;
  v_total integer;
  v_code text;
begin
  v_order := public.bilevo_reserve_order(
    p_customer_id, p_items, p_idempotency_key
  );
  v_order_id := (v_order->>'order_id')::uuid;

  if nullif(trim(coalesce(p_coupon_code, '')), '') is null then
    return v_order;
  end if;

  v_code := upper(trim(p_coupon_code));

  select tt.event_id
    into v_event_id
  from public.order_items oi
  join public.ticket_types tt on tt.id = oi.ticket_type_id
  where oi.order_id = v_order_id
  order by tt.event_id
  limit 1;

  if v_event_id is null or exists (
    select 1
    from public.order_items oi
    join public.ticket_types tt on tt.id = oi.ticket_type_id
    where oi.order_id = v_order_id
      and tt.event_id <> v_event_id
  ) then
    raise exception 'O cupom só pode ser usado em um único evento por pedido.';
  end if;

  select * into v_coupon
  from public.event_coupons c
  where c.event_id = v_event_id
    and c.code = v_code
  for update;

  if not found or not v_coupon.active then
    raise exception 'Cupom inválido ou inativo.';
  end if;

  if v_coupon.starts_at is not null and now() < v_coupon.starts_at then
    raise exception 'Este cupom ainda não está válido.';
  end if;

  if v_coupon.expires_at is not null and now() > v_coupon.expires_at then
    raise exception 'Este cupom expirou.';
  end if;

  if v_coupon.max_uses is not null
     and v_coupon.uses_count >= v_coupon.max_uses then
    raise exception 'Este cupom atingiu o limite de utilizações.';
  end if;

  select subtotal_cents, fees_cents
    into v_subtotal, v_fees
  from public.orders
  where id = v_order_id
  for update;

  if v_coupon.discount_type = 'percent' then
    v_discount := floor(v_subtotal::numeric * v_coupon.discount_value / 100)::integer;
  else
    v_discount := least(v_subtotal, v_coupon.discount_value);
  end if;

  v_total := greatest(0, v_subtotal - v_discount) + v_fees;

  update public.orders
  set coupon_id = v_coupon.id,
      coupon_code = v_coupon.code,
      discount_cents = v_discount,
      total_cents = v_total
  where id = v_order_id;

  -- Uses are atomically reserved when checkout creates the order.
  update public.event_coupons
  set uses_count = uses_count + 1
  where id = v_coupon.id;

  return jsonb_build_object(
    'order_id', v_order_id,
    'total_cents', v_total,
    'discount_cents', v_discount,
    'coupon_code', v_coupon.code,
    'status', v_order->>'status',
    'existing', false
  );
end;
$$;

revoke all on function public.bilevo_reserve_order_with_coupon(uuid, jsonb, text, text)
from public, anon, authenticated;
grant execute on function public.bilevo_reserve_order_with_coupon(uuid, jsonb, text, text)
to service_role;

commit;

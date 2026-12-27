-- BILEVO: ingressos, lotes, cupons e base segura de pagamentos.
-- Aplicar depois das migrations anteriores pelo Supabase SQL Editor.
begin;

alter table public.ticket_types
  add column if not exists ticket_code text,
  add column if not exists ticket_kind text not null default 'paid'
    check (ticket_kind in ('free','paid')),
  add column if not exists min_per_order integer not null default 1
    check (min_per_order > 0),
  add column if not exists max_per_order integer not null default 5
    check (max_per_order >= min_per_order),
  add column if not exists sort_order integer not null default 0,
  add column if not exists lot_label text,
  add column if not exists is_hidden boolean not null default false;

-- Ingressos gratuitos nunca podem ter preço ou taxa.
alter table public.ticket_types
  drop constraint if exists ticket_type_price_matches_kind;
alter table public.ticket_types
  add constraint ticket_type_price_matches_kind
  check (
    (ticket_kind = 'free' and price_cents = 0 and service_fee_cents = 0)
    or (ticket_kind = 'paid' and price_cents > 0)
  );

alter table public.events
  add column if not exists currency text not null default 'BRL',
  add column if not exists ticket_sales_enabled boolean not null default false,
  add column if not exists age_rating text,
  add column if not exists event_timezone text not null default 'America/Manaus';

alter table public.orders
  add column if not exists payment_method text
    check (payment_method is null or payment_method in ('pix','credit_card','debit_card','free')),
  add column if not exists checkout_reference text,
  add column if not exists payment_status text not null default 'not_started'
    check (payment_status in ('not_started','pending','approved','rejected','cancelled','refunded','chargeback')),
  add column if not exists customer_email text,
  add column if not exists customer_name text;

create unique index if not exists orders_checkout_reference_uidx
  on public.orders(checkout_reference) where checkout_reference is not null;

create table if not exists public.event_coupons (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  code text not null,
  discount_type text not null check (discount_type in ('percent','fixed')),
  discount_value integer not null check (discount_value > 0),
  usage_limit integer check (usage_limit is null or usage_limit > 0),
  usage_count integer not null default 0 check (usage_count >= 0),
  starts_at timestamptz,
  ends_at timestamptz,
  min_order_cents integer not null default 0 check (min_order_cents >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  unique(event_id, code),
  constraint coupon_percent_valid check (discount_type <> 'percent' or discount_value <= 100)
);

create table if not exists public.payment_transactions (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete restrict,
  provider text not null,
  provider_payment_id text,
  provider_preference_id text,
  payment_method text,
  status text not null default 'created'
    check (status in ('created','pending','approved','rejected','cancelled','refunded','chargeback')),
  amount_cents integer not null check (amount_cents >= 0),
  currency text not null default 'BRL',
  checkout_url text,
  pix_qr_code text,
  pix_copy_paste text,
  provider_payload jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  paid_at timestamptz,
  unique(provider, provider_payment_id)
);

create index if not exists event_coupons_event_active_idx
  on public.event_coupons(event_id, active);
create index if not exists payment_transactions_order_idx
  on public.payment_transactions(order_id, created_at desc);

alter table public.event_coupons enable row level security;
alter table public.payment_transactions enable row level security;

drop policy if exists "organizers manage own event coupons" on public.event_coupons;
create policy "organizers manage own event coupons" on public.event_coupons
  for all using (
    public.is_admin() or exists (
      select 1 from public.events e
      join public.organizers o on o.id = e.organizer_id
      where e.id = event_id and o.owner_id = auth.uid()
    )
  )
  with check (
    public.is_admin() or exists (
      select 1 from public.events e
      join public.organizers o on o.id = e.organizer_id
      where e.id = event_id and o.owner_id = auth.uid()
    )
  );

drop policy if exists "customers read own payment transactions" on public.payment_transactions;
create policy "customers read own payment transactions" on public.payment_transactions
  for select using (
    public.is_admin() or exists (
      select 1 from public.orders o
      where o.id = order_id and o.customer_id = auth.uid()
    )
  );

grant select, insert, update, delete on public.event_coupons to authenticated;
grant select on public.payment_transactions to authenticated;
revoke insert, update, delete on public.payment_transactions from anon, authenticated;

-- Pagamentos, estoque, resgates de cupom e emissão de ingressos devem ser
-- executados exclusivamente por Edge Functions confiáveis (service role).
commit;

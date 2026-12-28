-- BILEVO core schema. Apply with Supabase CLI or SQL Editor.
create extension if not exists pgcrypto with schema extensions;

create type public.app_role as enum ('customer','organizer','admin');
create type public.event_status as enum ('draft','pending_review','published','rejected','cancelled','completed');
create type public.order_status as enum ('pending','paid','cancelled','refunded','expired');
create type public.ticket_status as enum ('valid','used','cancelled','refunded');

create table public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text,
  phone text,
  role public.app_role not null default 'customer',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer
set search_path = public
as $$
begin
  insert into public.profiles(id, full_name)
  values (new.id, coalesce(new.raw_user_meta_data->>'full_name', new.raw_user_meta_data->>'name'))
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created_bilevo on auth.users;
create trigger on_auth_user_created_bilevo
after insert on auth.users
for each row execute procedure public.handle_new_user();

create table public.organizers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null references public.profiles(id),
  legal_name text not null,
  display_name text not null,
  tax_id text,
  contact_email text not null,
  verification_status text not null default 'pending'
    check (verification_status in ('pending','approved','rejected','suspended')),
  created_at timestamptz not null default now(),
  unique(owner_id)
);

create table public.imported_events (
  id uuid primary key default gen_random_uuid(),
  provider text not null,
  provider_event_id text not null,
  source_url text,
  name text not null,
  description text,
  image_url text,
  category text,
  venue_name text,
  city text,
  state_code text,
  starts_at timestamptz,
  ends_at timestamptz,
  currency text default 'BRL',
  source_payload jsonb not null default '{}'::jsonb,
  review_status text not null default 'pending'
    check (review_status in ('pending','approved','rejected','duplicate')),
  imported_at timestamptz not null default now(),
  reviewed_by uuid references public.profiles(id),
  reviewed_at timestamptz,
  unique(provider, provider_event_id)
);

create table public.events (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references public.organizers(id),
  imported_event_id uuid references public.imported_events(id),
  title text not null,
  description text,
  category text,
  image_url text,
  venue_name text not null,
  address text,
  city text not null,
  state_code text not null,
  starts_at timestamptz not null,
  ends_at timestamptz,
  status public.event_status not null default 'draft',
  sales_start timestamptz,
  sales_end timestamptz,
  terms_url text,
  authorization_reference text,
  authorization_confirmed_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint event_authorization_required check (
    status not in ('published') or
    (authorization_confirmed_at is not null and authorization_reference is not null)
  )
);

create table public.ticket_types (
  id uuid primary key default gen_random_uuid(),
  event_id uuid not null references public.events(id) on delete cascade,
  name text not null,
  description text,
  price_cents integer not null check (price_cents >= 0),
  service_fee_cents integer not null default 0 check (service_fee_cents >= 0),
  quantity_total integer not null check (quantity_total > 0),
  quantity_sold integer not null default 0 check (quantity_sold >= 0),
  quantity_reserved integer not null default 0 check (quantity_reserved >= 0),
  sales_start timestamptz,
  sales_end timestamptz,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint ticket_inventory_valid check (quantity_sold + quantity_reserved <= quantity_total)
);

create table public.orders (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.profiles(id),
  status public.order_status not null default 'pending',
  subtotal_cents integer not null check (subtotal_cents >= 0),
  fees_cents integer not null default 0 check (fees_cents >= 0),
  total_cents integer not null check (total_cents >= 0),
  currency text not null default 'BRL',
  payment_provider text,
  provider_payment_id text,
  idempotency_key text not null unique,
  expires_at timestamptz not null,
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create table public.order_items (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null references public.orders(id) on delete cascade,
  ticket_type_id uuid not null references public.ticket_types(id),
  quantity integer not null check (quantity > 0),
  unit_price_cents integer not null check (unit_price_cents >= 0),
  line_total_cents integer not null check (line_total_cents >= 0)
);

create table public.tickets (
  id uuid primary key default gen_random_uuid(),
  order_item_id uuid not null references public.order_items(id),
  event_id uuid not null references public.events(id),
  ticket_type_id uuid not null references public.ticket_types(id),
  owner_id uuid not null references public.profiles(id),
  qr_token_hash text not null unique,
  status public.ticket_status not null default 'valid',
  issued_at timestamptz not null default now(),
  checked_in_at timestamptz,
  checked_in_by uuid references public.profiles(id)
);

create table public.organizer_payouts (
  id uuid primary key default gen_random_uuid(),
  organizer_id uuid not null references public.organizers(id),
  event_id uuid references public.events(id),
  amount_cents integer not null check (amount_cents > 0),
  status text not null default 'pending'
    check (status in ('pending','approved','processing','paid','rejected','cancelled')),
  payment_reference text,
  receipt_url text,
  approved_by uuid references public.profiles(id),
  paid_at timestamptz,
  created_at timestamptz not null default now()
);

create index events_public_listing_idx on public.events(status, starts_at, city);
create index imported_events_review_idx on public.imported_events(review_status, imported_at desc);
create index tickets_owner_idx on public.tickets(owner_id, issued_at desc);
create index orders_customer_idx on public.orders(customer_id, created_at desc);
create index payouts_status_idx on public.organizer_payouts(status, created_at desc);

create or replace function public.current_app_role()
returns public.app_role language sql stable security definer
set search_path = public
as $$
  select role from public.profiles where id = auth.uid();
$$;

create or replace function public.is_admin()
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists(select 1 from public.profiles p where p.id = auth.uid() and p.role = 'admin');
$$;

create or replace function public.is_approved_organizer(target uuid)
returns boolean language sql stable security definer
set search_path = public
as $$
  select exists(
    select 1 from public.organizers o
    where o.id = target and o.owner_id = auth.uid() and o.verification_status = 'approved'
  );
$$;

alter table public.profiles enable row level security;
alter table public.organizers enable row level security;
alter table public.imported_events enable row level security;
alter table public.events enable row level security;
alter table public.ticket_types enable row level security;
alter table public.orders enable row level security;
alter table public.order_items enable row level security;
alter table public.tickets enable row level security;
alter table public.organizer_payouts enable row level security;

create policy "profiles read own or admin" on public.profiles for select
using (id = auth.uid() or public.is_admin());
create policy "profiles update own basic fields" on public.profiles for update
using (id = auth.uid()) with check (id = auth.uid() and role = public.current_app_role());

create policy "organizers read owner or admin" on public.organizers for select
using (owner_id = auth.uid() or public.is_admin());
create policy "organizers create own" on public.organizers for insert
with check (owner_id = auth.uid() and verification_status = 'pending');
create policy "organizers update admin only" on public.organizers for update
using (public.is_admin()) with check (public.is_admin());

create policy "published events visible" on public.events for select
using (status = 'published' or public.is_admin() or exists(
  select 1 from public.organizers o where o.id = organizer_id and o.owner_id = auth.uid()
));
create policy "approved organizer creates draft" on public.events for insert
with check (public.is_approved_organizer(organizer_id) and status = 'draft');
create policy "owner edits own event or admin" on public.events for update
using (public.is_admin() or exists(select 1 from public.organizers o where o.id = organizer_id and o.owner_id = auth.uid()))
with check (public.is_admin() or (status in ('draft','pending_review') and exists(select 1 from public.organizers o where o.id = organizer_id and o.owner_id = auth.uid())));

create policy "published ticket types visible" on public.ticket_types for select
using (exists(select 1 from public.events e where e.id = event_id and e.status = 'published') or public.is_admin());
create policy "organizer creates ticket types" on public.ticket_types for insert
with check (public.is_admin() or exists(select 1 from public.events e join public.organizers o on o.id=e.organizer_id where e.id=event_id and o.owner_id=auth.uid()));
create policy "admin updates ticket inventory" on public.ticket_types for update
using (public.is_admin()) with check (public.is_admin());
create policy "organizer deletes own ticket types" on public.ticket_types for delete
using (public.is_admin() or exists(select 1 from public.events e join public.organizers o on o.id=e.organizer_id where e.id=event_id and o.owner_id=auth.uid()));

create policy "imported events admin only" on public.imported_events for all
using (public.is_admin()) with check (public.is_admin());

create policy "orders customer or admin read" on public.orders for select
using (customer_id = auth.uid() or public.is_admin());
create policy "order items customer or admin read" on public.order_items for select
using (exists(select 1 from public.orders o where o.id=order_id and (o.customer_id=auth.uid() or public.is_admin())));
create policy "tickets owner or admin read" on public.tickets for select
using (owner_id = auth.uid() or public.is_admin());
create policy "payouts admin or organizer read" on public.organizer_payouts for select
using (public.is_admin() or exists(select 1 from public.organizers o where o.id=organizer_id and o.owner_id=auth.uid()));

-- No client-side insert/update policies for orders, tickets, inventory or payouts.
-- Trusted Edge Functions using the service role must perform checkout, payment webhooks,
-- ticket issuance, check-in and payout state transitions. Never expose service-role keys.

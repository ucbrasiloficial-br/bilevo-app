-- Expand BILEVO public discovery catalogue beyond Manaus and Brasilia.
-- These are informational listings only, not ticket inventory or checkout authorization.
alter table public.public_event_discoveries
  drop constraint if exists public_event_discoveries_city_check;

alter table public.public_event_discoveries
  drop constraint if exists public_event_discoveries_state_code_check;

create index if not exists public_event_discoveries_state_city_date_idx
  on public.public_event_discoveries(state_code, city, active, starts_at);

comment on table public.public_event_discoveries is
  'Informational public event discovery listings. This table is not ticket inventory and must never be used to authorize checkout.';

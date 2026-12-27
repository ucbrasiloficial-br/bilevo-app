-- Public app listing access for events is restricted by the existing
-- "published events visible" RLS policy. This grant only permits SELECT;
-- it does not expose drafts, pending events, ticket inventory, orders or payments.
grant select on table public.events to anon, authenticated;

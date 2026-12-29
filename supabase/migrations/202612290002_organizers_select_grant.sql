-- BILEVO: allow PostgREST to evaluate public event RLS policies.
-- Row-level security remains enabled and continues to restrict organizer rows.
begin;

grant select on table public.organizers to anon, authenticated;

commit;

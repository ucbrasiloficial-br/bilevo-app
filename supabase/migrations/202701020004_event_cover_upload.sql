-- BILEVO: public event cover images with organizer-scoped upload permissions.
begin;

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'event-covers',
  'event-covers',
  true,
  8388608,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = true,
    file_size_limit = 8388608,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists "BILEVO public read event covers" on storage.objects;
create policy "BILEVO public read event covers"
on storage.objects for select
to anon, authenticated
using (bucket_id = 'event-covers');

drop policy if exists "BILEVO organizer uploads own event covers" on storage.objects;
create policy "BILEVO organizer uploads own event covers"
on storage.objects for insert
to authenticated
with check (
  bucket_id = 'event-covers'
  and exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id::text = (storage.foldername(name))[1]
      and o.owner_id = auth.uid()
  )
);

drop policy if exists "BILEVO organizer updates own event covers" on storage.objects;
create policy "BILEVO organizer updates own event covers"
on storage.objects for update
to authenticated
using (
  bucket_id = 'event-covers'
  and exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id::text = (storage.foldername(name))[1]
      and o.owner_id = auth.uid()
  )
)
with check (
  bucket_id = 'event-covers'
  and exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id::text = (storage.foldername(name))[1]
      and o.owner_id = auth.uid()
  )
);

drop policy if exists "BILEVO organizer deletes own event covers" on storage.objects;
create policy "BILEVO organizer deletes own event covers"
on storage.objects for delete
to authenticated
using (
  bucket_id = 'event-covers'
  and exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id::text = (storage.foldername(name))[1]
      and o.owner_id = auth.uid()
  )
);

commit;

-- BILEVO: organizer check-in report, restricted to event owner/admin.
begin;

create or replace function public.bilevo_event_checkin_summary(p_event_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_result jsonb;
begin
  if auth.uid() is null then
    raise exception 'Autenticação necessária.' using errcode = '28000';
  end if;

  if not exists (
    select 1
    from public.events e
    join public.organizers o on o.id = e.organizer_id
    where e.id = p_event_id
      and (o.owner_id = auth.uid() or public.is_admin())
  ) then
    raise exception 'Você não tem acesso ao relatório deste evento.' using errcode = '42501';
  end if;

  select jsonb_build_object(
    'total', count(*)::bigint,
    'valid', count(*) filter (where t.status = 'valid')::bigint,
    'checked_in', count(*) filter (where t.status = 'used')::bigint,
    'cancelled', count(*) filter (where t.status = 'cancelled')::bigint,
    'refunded', count(*) filter (where t.status = 'refunded')::bigint,
    'last_checkin_at', max(t.checked_in_at),
    'by_lot', coalesce((
      select jsonb_agg(jsonb_build_object(
        'ticket_type_id', x.ticket_type_id,
        'name', x.name,
        'total', x.total,
        'checked_in', x.checked_in,
        'valid', x.valid
      ) order by x.name)
      from (
        select tt.id ticket_type_id, tt.name,
          count(t2.id)::bigint total,
          count(t2.id) filter (where t2.status = 'used')::bigint checked_in,
          count(t2.id) filter (where t2.status = 'valid')::bigint valid
        from public.ticket_types tt
        left join public.tickets t2 on t2.ticket_type_id = tt.id and t2.event_id = p_event_id
        where tt.event_id = p_event_id
        group by tt.id, tt.name
      ) x
    ), '[]'::jsonb)
  ) into v_result
  from public.tickets t
  where t.event_id = p_event_id;

  return coalesce(v_result, '{}'::jsonb);
end;
$$;

revoke all on function public.bilevo_event_checkin_summary(uuid) from public, anon;
grant execute on function public.bilevo_event_checkin_summary(uuid) to authenticated;

commit;

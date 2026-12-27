begin;
create or replace function public.bilevo_set_event_sales_enabled(p_event_id uuid,p_enabled boolean)
returns boolean language plpgsql security definer set search_path=public as $$
declare e public.events%rowtype; owner_id uuid;
begin
 select * into e from public.events where id=p_event_id for update;
 if not found or e.status<>'published' then raise exception 'O evento precisa estar publicado.'; end if;
 select o.owner_id into owner_id from public.organizers o where o.id=e.organizer_id;
 if owner_id is distinct from auth.uid() and not public.is_admin() then raise exception 'Sem permissão.'; end if;
 if p_enabled and not exists(select 1 from public.ticket_types where event_id=p_event_id and active and not is_hidden) then raise exception 'Cadastre ao menos um lote ativo.'; end if;
 update public.events set ticket_sales_enabled=p_enabled,updated_at=now() where id=p_event_id;
 return true;
end; $$;
revoke all on function public.bilevo_set_event_sales_enabled(uuid,boolean) from public,anon;
grant execute on function public.bilevo_set_event_sales_enabled(uuid,boolean) to authenticated;
commit;
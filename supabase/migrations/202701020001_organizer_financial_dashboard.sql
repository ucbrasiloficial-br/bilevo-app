-- BILEVO: secure organizer financial dashboard.
begin;

create or replace function public.bilevo_organizer_financial_summary(p_organizer_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_result jsonb;
begin
  if v_uid is null then
    raise exception 'Autenticação necessária.' using errcode = '28000';
  end if;
  if not exists (
    select 1 from public.organizers o
    where o.id = p_organizer_id and (o.owner_id = v_uid or public.is_admin())
  ) then
    raise exception 'Você não tem acesso aos dados financeiros desta organização.'
      using errcode = '42501';
  end if;

  select jsonb_build_object(
    'paid_orders', coalesce((select count(distinct ord.id)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'paid' and ev.organizer_id = p_organizer_id), 0),
    'paid_total_cents', coalesce((select sum(oi.line_total_cents + tt.service_fee_cents * oi.quantity)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'paid' and ev.organizer_id = p_organizer_id), 0),
    'ticket_sales_cents', coalesce((select sum(oi.line_total_cents)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'paid' and ev.organizer_id = p_organizer_id), 0),
    'fees_cents', coalesce((select sum(tt.service_fee_cents * oi.quantity)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'paid' and ev.organizer_id = p_organizer_id), 0),
    'pending_orders', coalesce((select count(distinct ord.id)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'pending' and ev.organizer_id = p_organizer_id), 0),
    'pending_total_cents', coalesce((select sum(oi.line_total_cents + tt.service_fee_cents * oi.quantity)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'pending' and ev.organizer_id = p_organizer_id), 0),
    'tickets_sold', coalesce((select sum(oi.quantity)
      from public.orders ord
      join public.order_items oi on oi.order_id = ord.id
      join public.ticket_types tt on tt.id = oi.ticket_type_id
      join public.events ev on ev.id = tt.event_id
      where ord.status = 'paid' and ev.organizer_id = p_organizer_id), 0),
    'payout_pending_cents', coalesce((select sum(amount_cents) from public.organizer_payouts
      where organizer_id = p_organizer_id and status in ('pending','approved','processing')), 0),
    'payout_paid_cents', coalesce((select sum(amount_cents) from public.organizer_payouts
      where organizer_id = p_organizer_id and status = 'paid'), 0),
    'events', coalesce((
      select jsonb_agg(jsonb_build_object('event_id', x.event_id, 'title', x.title,
        'tickets_sold', x.tickets_sold, 'ticket_sales_cents', x.ticket_sales_cents)
        order by x.ticket_sales_cents desc)
      from (
        select ev.id event_id, ev.title,
          coalesce(sum(case when ord.status = 'paid' then oi.quantity else 0 end),0)::bigint tickets_sold,
          coalesce(sum(case when ord.status = 'paid' then oi.line_total_cents else 0 end),0)::bigint ticket_sales_cents
        from public.events ev
        left join public.ticket_types tt on tt.event_id = ev.id
        left join public.order_items oi on oi.ticket_type_id = tt.id
        left join public.orders ord on ord.id = oi.order_id
        where ev.organizer_id = p_organizer_id
        group by ev.id, ev.title
      ) x
    ), '[]'::jsonb),
    'daily_sales', coalesce((
      select jsonb_agg(jsonb_build_object('day', d.day::date::text, 'amount_cents', coalesce(s.amount_cents,0)) order by d.day)
      from generate_series(current_date - 13, current_date, interval '1 day') d(day)
      left join (
        select ord.paid_at::date day, sum(oi.line_total_cents)::bigint amount_cents
        from public.orders ord
        join public.order_items oi on oi.order_id = ord.id
        join public.ticket_types tt on tt.id = oi.ticket_type_id
        join public.events ev on ev.id = tt.event_id
        where ord.status = 'paid' and ord.paid_at >= current_date - 13
          and ev.organizer_id = p_organizer_id
        group by ord.paid_at::date
      ) s on s.day = d.day::date
    ), '[]'::jsonb)
  ) into v_result;
  return v_result;
end;
$$;

revoke all on function public.bilevo_organizer_financial_summary(uuid) from public, anon;
grant execute on function public.bilevo_organizer_financial_summary(uuid) to authenticated;
commit;

-- Atomic stock reservation and payment finalization for BILEVO.
begin;

alter table public.tickets add column if not exists qr_code_payload text;
create unique index if not exists tickets_qr_payload_uidx
  on public.tickets(qr_code_payload) where qr_code_payload is not null;

create or replace function public.bilevo_reserve_order(
  p_customer_id uuid,
  p_items jsonb,
  p_idempotency_key text
) returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_item jsonb;
  v_ticket public.ticket_types%rowtype;
  v_event public.events%rowtype;
  v_order_id uuid := gen_random_uuid();
  v_qty integer;
  v_subtotal integer := 0;
  v_fees integer := 0;
  v_total integer := 0;
  v_result_items jsonb := '[]'::jsonb;
  v_existing public.orders%rowtype;
begin
  if p_customer_id is null or jsonb_typeof(p_items) <> 'array'
     or jsonb_array_length(p_items) = 0 or jsonb_array_length(p_items) > 10 then
    raise exception 'Carrinho inválido.';
  end if;

  select * into v_existing from public.orders where idempotency_key = p_idempotency_key;
  if found then
    if v_existing.customer_id <> p_customer_id then raise exception 'Chave de pedido inválida.'; end if;
    return jsonb_build_object('order_id',v_existing.id,'total_cents',v_existing.total_cents,'status',v_existing.status,'existing',true);
  end if;

  -- Lock ticket rows in stable order to prevent overselling under concurrent checkouts.
  for v_item in
    select value from jsonb_array_elements(p_items)
    order by (value->>'ticket_type_id')
  loop
    v_qty := (v_item->>'quantity')::integer;
    if v_qty < 1 or v_qty > 8 then raise exception 'Quantidade por tipo inválida.'; end if;
    select * into v_ticket from public.ticket_types
      where id = (v_item->>'ticket_type_id')::uuid and active = true
      for update;
    if not found then raise exception 'Ingresso indisponível.'; end if;

    select * into v_event from public.events where id = v_ticket.event_id;
    if not found or v_event.status <> 'published' or not v_event.ticket_sales_enabled then
      raise exception 'Vendas não estão abertas para este evento.';
    end if;
    if v_ticket.sales_start is not null and now() < v_ticket.sales_start then raise exception 'Vendas ainda não começaram.'; end if;
    if v_ticket.sales_end is not null and now() > v_ticket.sales_end then raise exception 'Vendas encerradas.'; end if;
    if v_event.sales_start is not null and now() < v_event.sales_start then raise exception 'Vendas ainda não começaram.'; end if;
    if v_event.sales_end is not null and now() > v_event.sales_end then raise exception 'Vendas encerradas.'; end if;
    if v_ticket.quantity_sold + v_ticket.quantity_reserved + v_qty > v_ticket.quantity_total then
      raise exception 'Quantidade indisponível para o ingresso %.', v_ticket.name;
    end if;
    v_subtotal := v_subtotal + (v_ticket.price_cents * v_qty);
    v_fees := v_fees + (v_ticket.service_fee_cents * v_qty);
    v_result_items := v_result_items || jsonb_build_array(jsonb_build_object(
      'ticket_type_id',v_ticket.id,'event_id',v_ticket.event_id,
      'title',v_event.title || ' - ' || v_ticket.name,
      'quantity',v_qty,'unit_price_cents',v_ticket.price_cents,
      'service_fee_cents',v_ticket.service_fee_cents,
      'unit_amount',round(v_ticket.price_cents::numeric / 100,2)
    ));
  end loop;

  v_total := v_subtotal + v_fees;
  insert into public.orders(id,customer_id,status,subtotal_cents,fees_cents,total_cents,currency,
    payment_provider,idempotency_key,expires_at,payment_method,payment_status)
  values(v_order_id,p_customer_id,'pending',v_subtotal,v_fees,v_total,'BRL',
    'mercado_pago',p_idempotency_key,now()+interval '20 minutes',
    case when v_total = 0 then 'free' else 'pix' end,
    case when v_total = 0 then 'approved' else 'pending' end);

  for v_item in select value from jsonb_array_elements(p_items) loop
    v_qty := (v_item->>'quantity')::integer;
    select * into v_ticket from public.ticket_types where id=(v_item->>'ticket_type_id')::uuid for update;
    insert into public.order_items(order_id,ticket_type_id,quantity,unit_price_cents,line_total_cents)
    values(v_order_id,v_ticket.id,v_qty,v_ticket.price_cents,v_ticket.price_cents*v_qty);
    update public.ticket_types set quantity_reserved=quantity_reserved+v_qty where id=v_ticket.id;
  end loop;

  return jsonb_build_object('order_id',v_order_id,'total_cents',v_total,'currency','BRL',
    'items',v_result_items,'status',case when v_total=0 then 'paid' else 'pending' end,'existing',false);
end;
$$;

create or replace function public.bilevo_finalize_paid_order(p_order_id uuid,p_provider_payment_id text)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_item record;
  v_token text;
begin
  select * into v_order from public.orders where id=p_order_id for update;
  if not found then return false; end if;
  if v_order.status='paid' then return true; end if;
  if v_order.status <> 'pending' then return false; end if;

  update public.orders set status='paid',payment_status='approved',
    provider_payment_id=p_provider_payment_id,paid_at=now()
    where id=p_order_id;

  for v_item in select * from public.order_items where order_id=p_order_id loop
    update public.ticket_types set
      quantity_reserved=greatest(0,quantity_reserved-v_item.quantity),
      quantity_sold=quantity_sold+v_item.quantity
      where id=v_item.ticket_type_id;
    for i in 1..v_item.quantity loop
      v_token := gen_random_uuid()::text;
      insert into public.tickets(order_item_id,event_id,ticket_type_id,owner_id,qr_token_hash,qr_code_payload)
      select v_item.id,tt.event_id,v_item.ticket_type_id,v_order.customer_id,
        encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'),'hex'),v_token
      from public.ticket_types tt where tt.id=v_item.ticket_type_id;
    end loop;
  end loop;
  return true;
end;
$$;

create or replace function public.bilevo_mark_order_failed(p_order_id uuid,p_status text,p_payment_id text default null)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare v_order public.orders%rowtype; v_item record;
begin
  if p_status not in ('rejected','cancelled','refunded','chargeback') then raise exception 'Status inválido.'; end if;
  select * into v_order from public.orders where id=p_order_id for update;
  if not found or v_order.status='paid' then return false; end if;
  for v_item in select ticket_type_id, sum(quantity)::integer quantity
    from public.order_items where order_id=p_order_id group by ticket_type_id
  loop
    update public.ticket_types set quantity_reserved=greatest(0,quantity_reserved-v_item.quantity)
      where id=v_item.ticket_type_id;
  end loop;
  update public.orders set status=case when p_status='cancelled' then 'cancelled' else status end,
    payment_status=p_status,provider_payment_id=coalesce(p_payment_id,provider_payment_id)
    where id=p_order_id;
  return true;
end;
$$;

revoke all on function public.bilevo_reserve_order(uuid,jsonb,text) from public, anon, authenticated;
revoke all on function public.bilevo_finalize_paid_order(uuid,text) from public, anon, authenticated;
revoke all on function public.bilevo_mark_order_failed(uuid,text,text) from public, anon, authenticated;
grant execute on function public.bilevo_reserve_order(uuid,jsonb,text) to service_role;
grant execute on function public.bilevo_finalize_paid_order(uuid,text) to service_role;
grant execute on function public.bilevo_mark_order_failed(uuid,text,text) to service_role;
commit;

-- BILEVO: hardening da conciliacao Pix e emissao idempotente.
begin;

-- O service_role precisa de privilegios SQL explicitos para as operacoes
-- diretas das Edge Functions. RLS continua ativa para os demais papeis.
grant usage on schema public to service_role;
grant select, update on public.orders to service_role;
grant select, insert, update on public.payment_transactions to service_role;
grant select on public.order_items to service_role;
grant select, update on public.ticket_types to service_role;
grant select, insert, update on public.tickets to service_role;

-- Registra a transacao e vincula o pagamento ao pedido na mesma transacao SQL.
create or replace function public.bilevo_record_payment(
  p_order_id uuid,
  p_provider_payment_id text,
  p_payment_method text,
  p_amount_cents integer,
  p_currency text,
  p_pix_qr_code text,
  p_pix_copy_paste text,
  p_provider_payload jsonb
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_existing_order_id uuid;
begin
  if p_provider_payment_id is null or length(trim(p_provider_payment_id)) = 0 then
    raise exception 'ID do pagamento ausente.';
  end if;

  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then
    raise exception 'Pedido não encontrado.';
  end if;

  if p_amount_cents <> v_order.total_cents
     or coalesce(p_currency, 'BRL') <> coalesce(v_order.currency, 'BRL') then
    raise exception 'Valor ou moeda da transação não corresponde ao pedido.';
  end if;

  select order_id into v_existing_order_id
  from public.payment_transactions
  where provider = 'mercado_pago'
    and provider_payment_id = p_provider_payment_id
  for update;

  if found and v_existing_order_id <> p_order_id then
    raise exception 'Este pagamento já está vinculado a outro pedido.';
  end if;

  insert into public.payment_transactions(
    order_id, provider, provider_payment_id, payment_method, status,
    amount_cents, currency, pix_qr_code, pix_copy_paste,
    provider_payload, updated_at
  ) values (
    p_order_id, 'mercado_pago', p_provider_payment_id, p_payment_method, 'pending',
    p_amount_cents, coalesce(p_currency, 'BRL'), p_pix_qr_code, p_pix_copy_paste,
    coalesce(p_provider_payload, '{}'::jsonb), now()
  )
  on conflict (provider, provider_payment_id) do update set
    payment_method = excluded.payment_method,
    amount_cents = excluded.amount_cents,
    currency = excluded.currency,
    pix_qr_code = coalesce(excluded.pix_qr_code, public.payment_transactions.pix_qr_code),
    pix_copy_paste = coalesce(excluded.pix_copy_paste, public.payment_transactions.pix_copy_paste),
    provider_payload = excluded.provider_payload,
    updated_at = now();

  update public.orders
  set payment_method = 'pix',
      payment_status = 'pending',
      provider_payment_id = p_provider_payment_id
  where id = p_order_id
    and status = 'pending';

  return true;
end;
$$;

revoke all on function public.bilevo_record_payment(uuid,text,text,integer,text,text,text,jsonb)
  from public, anon, authenticated;
grant execute on function public.bilevo_record_payment(uuid,text,text,integer,text,text,text,jsonb)
  to service_role;

-- A emissão é idempotente: se o pedido já foi pago, completa apenas os
-- ingressos que estiverem faltando, sem contabilizar o estoque duas vezes.
create or replace function public.bilevo_finalize_paid_order(
  p_order_id uuid,
  p_provider_payment_id text
) returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_order public.orders%rowtype;
  v_item record;
  v_token text;
  v_existing_count integer;
  v_missing_count integer;
  i integer;
  v_was_pending boolean;
begin
  select * into v_order
  from public.orders
  where id = p_order_id
  for update;

  if not found then return false; end if;
  if v_order.status not in ('pending', 'paid') then return false; end if;

  v_was_pending := v_order.status = 'pending';

  if v_was_pending then
    update public.orders
    set status = 'paid',
        payment_status = 'approved',
        provider_payment_id = p_provider_payment_id,
        paid_at = now()
    where id = p_order_id;
  elsif v_order.provider_payment_id is null and p_provider_payment_id is not null then
    update public.orders
    set provider_payment_id = p_provider_payment_id,
        payment_status = 'approved',
        paid_at = coalesce(paid_at, now())
    where id = p_order_id;
  end if;

  for v_item in
    select * from public.order_items where order_id = p_order_id
  loop
    if v_was_pending then
      update public.ticket_types
      set quantity_reserved = greatest(0, quantity_reserved - v_item.quantity),
          quantity_sold = quantity_sold + v_item.quantity
      where id = v_item.ticket_type_id;
    end if;

    select count(*)::integer into v_existing_count
    from public.tickets
    where order_item_id = v_item.id;

    v_missing_count := greatest(0, v_item.quantity - v_existing_count);

    for i in 1..v_missing_count loop
      v_token := gen_random_uuid()::text;

      insert into public.tickets(
        order_item_id, event_id, ticket_type_id, owner_id,
        qr_token_hash, qr_code_payload
      )
      select
        v_item.id, tt.event_id, v_item.ticket_type_id, v_order.customer_id,
        encode(extensions.digest(convert_to(v_token, 'UTF8'), 'sha256'), 'hex'),
        v_token
      from public.ticket_types tt
      where tt.id = v_item.ticket_type_id;
    end loop;
  end loop;

  return true;
end;
$$;

revoke all on function public.bilevo_finalize_paid_order(uuid,text)
  from public, anon, authenticated;
grant execute on function public.bilevo_finalize_paid_order(uuid,text)
  to service_role;

commit;

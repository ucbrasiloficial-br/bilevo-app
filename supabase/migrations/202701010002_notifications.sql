-- In-app notifications for order and payment lifecycle events.
begin;

create table if not exists public.notifications (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  title text not null,
  body text not null,
  notification_type text not null
    check (notification_type in ('order_paid','order_refunded','order_cancelled','system')),
  reference_id uuid references public.orders(id) on delete set null,
  read_at timestamptz,
  created_at timestamptz not null default now()
);

create unique index if not exists notifications_user_type_reference_uidx
  on public.notifications(user_id,notification_type,reference_id)
  where reference_id is not null;

create index if not exists notifications_user_created_idx
  on public.notifications(user_id,created_at desc);

alter table public.notifications enable row level security;

drop policy if exists "users read own notifications" on public.notifications;
create policy "users read own notifications"
  on public.notifications for select to authenticated
  using (user_id=auth.uid());

drop policy if exists "users mark own notifications read" on public.notifications;
create policy "users mark own notifications read"
  on public.notifications for update to authenticated
  using (user_id=auth.uid())
  with check (user_id=auth.uid());

revoke all on public.notifications from anon,authenticated;
grant select on public.notifications to authenticated;
grant update(read_at) on public.notifications to authenticated;

create or replace function public.bilevo_notify_order_status()
returns trigger
language plpgsql
security definer
set search_path=public
as $$
begin
  if new.status='paid' and old.status is distinct from 'paid' then
    insert into public.notifications(user_id,title,body,notification_type,reference_id)
    values(
      new.customer_id,
      'Pagamento confirmado',
      'Seu pagamento foi aprovado. Seus ingressos já estão disponíveis em Meus ingressos.',
      'order_paid',
      new.id
    )
    on conflict do nothing;
  elsif (new.status='refunded' and old.status is distinct from 'refunded')
     or (new.payment_status='refunded' and old.payment_status is distinct from 'refunded') then
    insert into public.notifications(user_id,title,body,notification_type,reference_id)
    values(
      new.customer_id,
      'Pedido reembolsado',
      'O pagamento deste pedido foi reembolsado. Consulte os detalhes no histórico de compras.',
      'order_refunded',
      new.id
    )
    on conflict do nothing;
  elsif (new.status in ('cancelled','expired') and old.status is distinct from new.status)
     or (new.payment_status='cancelled' and old.payment_status is distinct from 'cancelled') then
    insert into public.notifications(user_id,title,body,notification_type,reference_id)
    values(
      new.customer_id,
      'Pedido não concluído',
      'Seu pedido foi cancelado ou expirou. Consulte o histórico de compras para ver os detalhes.',
      'order_cancelled',
      new.id
    )
    on conflict do nothing;
  end if;
  return new;
end;
$$;

drop trigger if exists bilevo_notify_order_status on public.orders;
create trigger bilevo_notify_order_status
after update of status,payment_status on public.orders
for each row execute function public.bilevo_notify_order_status();

revoke all on function public.bilevo_notify_order_status() from public,anon,authenticated;
grant execute on function public.bilevo_notify_order_status() to service_role;

commit;

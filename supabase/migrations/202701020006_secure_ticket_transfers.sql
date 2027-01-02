-- BILEVO: secure ticket ownership transfer with QR rotation and audit trail.
begin;

create table if not exists public.ticket_transfers (
  id uuid primary key default gen_random_uuid(),
  ticket_id uuid not null references public.tickets(id) on delete restrict,
  sender_id uuid not null references public.profiles(id) on delete restrict,
  recipient_id uuid not null references public.profiles(id) on delete restrict,
  recipient_email text not null,
  status text not null default 'pending'
    check (status in ('pending','accepted','cancelled','expired')),
  created_at timestamptz not null default now(),
  accepted_at timestamptz,
  cancelled_at timestamptz,
  constraint ticket_transfer_not_self check (sender_id <> recipient_id)
);

create unique index if not exists ticket_transfers_one_pending_per_ticket
  on public.ticket_transfers(ticket_id) where status='pending';
create index if not exists ticket_transfers_recipient_idx
  on public.ticket_transfers(recipient_id,created_at desc);
create index if not exists ticket_transfers_sender_idx
  on public.ticket_transfers(sender_id,created_at desc);

alter table public.ticket_transfers enable row level security;
drop policy if exists "ticket transfer parties can read" on public.ticket_transfers;
create policy "ticket transfer parties can read"
  on public.ticket_transfers for select to authenticated
  using (sender_id=auth.uid() or recipient_id=auth.uid());
revoke all on public.ticket_transfers from anon,authenticated;
grant select on public.ticket_transfers to authenticated;

create or replace function public.bilevo_request_ticket_transfer(
  p_ticket_id uuid,
  p_recipient_email text
) returns uuid
language plpgsql
security definer
set search_path=public,auth,extensions
as $$
declare
  v_ticket public.tickets%rowtype;
  v_recipient uuid;
  v_transfer_id uuid;
  v_email text := lower(trim(coalesce(p_recipient_email,'')));
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.' using errcode='28000'; end if;
  if v_email='' or length(v_email)>254 or position('@' in v_email)<2 then
    raise exception 'Informe um e-mail válido.';
  end if;

  select * into v_ticket from public.tickets where id=p_ticket_id for update;
  if not found or v_ticket.owner_id<>auth.uid() then
    raise exception 'Este ingresso não pertence à sua conta.' using errcode='42501';
  end if;
  if v_ticket.status<>'valid' or v_ticket.checked_in_at is not null then
    raise exception 'Somente ingressos válidos e ainda não utilizados podem ser transferidos.';
  end if;

  select u.id into v_recipient from auth.users u where lower(u.email)=v_email and u.deleted_at is null limit 1;
  if v_recipient is null then
    raise exception 'Não encontramos uma conta BILEVO com esse e-mail. O destinatário precisa criar uma conta primeiro.';
  end if;
  if v_recipient=auth.uid() then raise exception 'Você não pode transferir um ingresso para sua própria conta.'; end if;

  if exists(select 1 from public.ticket_transfers where ticket_id=p_ticket_id and status='pending') then
    raise exception 'Este ingresso já possui uma transferência aguardando aceite.';
  end if;

  insert into public.ticket_transfers(ticket_id,sender_id,recipient_id,recipient_email)
  values(p_ticket_id,auth.uid(),v_recipient,v_email)
  returning id into v_transfer_id;

  insert into public.notifications(user_id,title,body,notification_type,reference_id)
  values(v_recipient,'Você recebeu uma transferência de ingresso',
    'Abra Meus ingressos e acesse Transferências para aceitar ou recusar o ingresso.',
    'ticket_transfer',null);
  return v_transfer_id;
end;
$$;

create or replace function public.bilevo_accept_ticket_transfer(p_transfer_id uuid)
returns boolean
language plpgsql
security definer
set search_path=public,auth,extensions
as $$
declare
  v_transfer public.ticket_transfers%rowtype;
  v_ticket public.tickets%rowtype;
  v_token text;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.' using errcode='28000'; end if;
  select * into v_transfer from public.ticket_transfers where id=p_transfer_id for update;
  if not found or v_transfer.recipient_id<>auth.uid() then
    raise exception 'Transferência não encontrada ou não destinada à sua conta.' using errcode='42501';
  end if;
  if v_transfer.status<>'pending' then raise exception 'Esta transferência não está mais pendente.'; end if;

  select * into v_ticket from public.tickets where id=v_transfer.ticket_id for update;
  if not found or v_ticket.owner_id<>v_transfer.sender_id or v_ticket.status<>'valid' or v_ticket.checked_in_at is not null then
    update public.ticket_transfers set status='expired' where id=p_transfer_id;
    raise exception 'O ingresso não está mais disponível para transferência.';
  end if;

  v_token := gen_random_uuid()::text;
  update public.tickets
    set owner_id=auth.uid(),
        qr_code_payload=v_token,
        qr_token_hash=encode(extensions.digest(convert_to(v_token,'UTF8'),'sha256'),'hex')
    where id=v_ticket.id;

  update public.ticket_transfers set status='accepted',accepted_at=now() where id=p_transfer_id;
  insert into public.notifications(user_id,title,body,notification_type,reference_id)
  values(v_transfer.sender_id,'Transferência concluída',
    'O destinatário aceitou a transferência. O QR Code anterior foi invalidado.',
    'ticket_transfer',null);
  insert into public.notifications(user_id,title,body,notification_type,reference_id)
  values(auth.uid(),'Ingresso recebido',
    'O ingresso foi transferido para você. Seu novo QR Code está disponível em Meus ingressos.',
    'ticket_transfer',null);
  return true;
end;
$$;

create or replace function public.bilevo_cancel_ticket_transfer(p_transfer_id uuid)
returns boolean
language plpgsql
security definer
set search_path=public
as $$
declare v_transfer public.ticket_transfers%rowtype;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta.' using errcode='28000'; end if;
  select * into v_transfer from public.ticket_transfers where id=p_transfer_id for update;
  if not found or v_transfer.sender_id<>auth.uid() then
    raise exception 'Transferência não encontrada.' using errcode='42501';
  end if;
  if v_transfer.status<>'pending' then raise exception 'Esta transferência não está mais pendente.'; end if;
  update public.ticket_transfers set status='cancelled',cancelled_at=now() where id=p_transfer_id;
  return true;
end;
$$;

alter table public.notifications drop constraint if exists notifications_notification_type_check;
alter table public.notifications add constraint notifications_notification_type_check
  check (notification_type in ('order_paid','order_refunded','order_cancelled','ticket_transfer','system'));

revoke all on function public.bilevo_request_ticket_transfer(uuid,text) from public,anon;
revoke all on function public.bilevo_accept_ticket_transfer(uuid) from public,anon;
revoke all on function public.bilevo_cancel_ticket_transfer(uuid) from public,anon;
grant execute on function public.bilevo_request_ticket_transfer(uuid,text) to authenticated;
grant execute on function public.bilevo_accept_ticket_transfer(uuid) to authenticated;
grant execute on function public.bilevo_cancel_ticket_transfer(uuid) to authenticated;

commit;

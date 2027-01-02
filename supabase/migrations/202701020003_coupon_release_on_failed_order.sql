-- Release a reserved coupon use when checkout is cancelled, rejected or expires.
begin;

create or replace function public.bilevo_release_coupon_reservation()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if old.coupon_id is not null
     and old.payment_status = 'pending'
     and (
       new.status in ('cancelled', 'expired')
       or new.payment_status in ('rejected', 'cancelled')
     ) then
    update public.event_coupons
    set uses_count = greatest(0, uses_count - 1)
    where id = old.coupon_id;
  end if;
  return new;
end;
$$;

drop trigger if exists bilevo_release_coupon_reservation on public.orders;
create trigger bilevo_release_coupon_reservation
after update of status, payment_status on public.orders
for each row
when (
  old.coupon_id is not null
  and old.payment_status = 'pending'
  and (
    new.status in ('cancelled', 'expired')
    or new.payment_status in ('rejected', 'cancelled')
  )
)
execute function public.bilevo_release_coupon_reservation();

revoke all on function public.bilevo_release_coupon_reservation() from public, anon, authenticated;

commit;

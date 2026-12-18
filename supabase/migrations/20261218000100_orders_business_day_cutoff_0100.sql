-- Lácteos La Unión · Jornada de pedidos hasta la 01:00
-- Los pedidos creados antes de la 01:00 (hora argentina) se imputan al día anterior.
-- Los pedidos urgentes que ya indiquen purchase_date conservan esa fecha.

create or replace function public.set_order_purchase_date()
returns trigger
language plpgsql
as $$
declare
  argentina_created_at timestamp without time zone;
begin
  if new.purchase_date is null then
    argentina_created_at :=
      coalesce(new.created_at, now()) at time zone 'America/Argentina/Buenos_Aires';

    new.purchase_date :=
      argentina_created_at::date
      - case when argentina_created_at::time < time '01:00' then 1 else 0 end;
  end if;

  return new;
end;
$$;

drop trigger if exists trg_set_order_purchase_date on public.orders;
create trigger trg_set_order_purchase_date
before insert on public.orders
for each row
execute function public.set_order_purchase_date();

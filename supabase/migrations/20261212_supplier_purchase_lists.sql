-- Lácteos La Unión · Listas de compra por jornada
-- Ejecutar una sola vez en Supabase SQL Editor.

alter table public.orders
  add column if not exists purchase_date date,
  add column if not exists is_urgent boolean not null default false;

-- Completar las jornadas de los pedidos existentes usando la fecha local argentina.
update public.orders
set purchase_date = (created_at at time zone 'America/Argentina/Buenos_Aires')::date
where purchase_date is null;

create index if not exists orders_purchase_date_idx
  on public.orders (purchase_date, created_at);

-- Los pedidos normales (incluidos los que llegan desde la web) toman automáticamente
-- la fecha local argentina. Los pedidos urgentes conservan la fecha indicada por gestión.
create or replace function public.set_order_purchase_date()
returns trigger
language plpgsql
as $$
begin
  if new.purchase_date is null then
    new.purchase_date :=
      (coalesce(new.created_at, now()) at time zone 'America/Argentina/Buenos_Aires')::date;
  end if;
  return new;
end;
$$;

drop trigger if exists trg_set_order_purchase_date on public.orders;
create trigger trg_set_order_purchase_date
before insert on public.orders
for each row
execute function public.set_order_purchase_date();

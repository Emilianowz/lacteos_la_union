-- Lácteos La Unión: soporte para vendedores y administración de usuarios.
-- Ejecutar una sola vez en Supabase SQL Editor.

alter table public.profiles
  add column if not exists email text;

update public.profiles p
set email = u.email
from auth.users u
where u.id = p.id
  and (p.email is null or p.email <> u.email);

create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.profiles (id, full_name, email, role, active)
  values (
    new.id,
    coalesce(new.raw_user_meta_data->>'full_name', ''),
    new.email,
    'seller',
    true
  )
  on conflict (id) do update
    set email = excluded.email;
  return new;
end;
$$;

-- Un vendedor puede editar únicamente los clientes que él mismo registró.
-- El WITH CHECK evita que transfiera la propiedad del cliente a otra cuenta.
drop policy if exists "customers_owner_update" on public.customers;
create policy "customers_owner_update" on public.customers
  for update to authenticated
  using (created_by = auth.uid() or public.is_admin())
  with check (created_by = auth.uid() or public.is_admin());

-- El perfil del usuario nuevo se crea automáticamente como seller.
-- La promoción a admin sigue siendo exclusiva del administrador mediante SQL.


-- Comprobación global de duplicados sin revelar datos de clientes ajenos.
-- Solo devuelve true/false para la combinación de nombre y teléfono.
create or replace function public.customer_duplicate_exists(p_name text, p_phone text)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.customers c
    where lower(regexp_replace(trim(coalesce(c.name, '')), '[[:space:]]+', ' ', 'g'))
        = lower(regexp_replace(trim(coalesce(p_name, '')), '[[:space:]]+', ' ', 'g'))
      and regexp_replace(coalesce(c.phone, ''), '[^0-9]', '', 'g')
        = regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g')
  );
$$;

revoke all on function public.customer_duplicate_exists(text, text) from public;
grant execute on function public.customer_duplicate_exists(text, text) to authenticated;


-- El vendedor puede registrar únicamente el evento inicial de su propio pedido.
-- No puede insertar cambios posteriores de estado.
drop policy if exists "order_status_history_seller_initial_insert" on public.order_status_history;
create policy "order_status_history_seller_initial_insert" on public.order_status_history
  for insert to authenticated
  with check (
    changed_by = auth.uid()
    and previous_status is null
    and new_status = 'pedido_tomado'
    and exists (
      select 1
      from public.orders o
      where o.id = order_id
        and o.created_by = auth.uid()
        and o.status = 'pedido_tomado'
    )
  );


-- La clasificación de comercio requiere validación administrativa.
-- Impide que un vendedor la asigne al crear o editar un cliente, incluso por API.
create or replace function public.protect_customer_type_for_sellers()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if not public.is_admin() then
    if tg_op = 'INSERT' and new.customer_type <> 'particular' then
      raise exception 'Solo un administrador puede registrar un cliente como comercio.';
    end if;
    if tg_op = 'UPDATE' and new.customer_type is distinct from old.customer_type then
      raise exception 'Solo un administrador puede cambiar la clasificación del cliente.';
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists protect_customer_type_for_sellers on public.customers;
create trigger protect_customer_type_for_sellers
  before insert or update of customer_type on public.customers
  for each row execute function public.protect_customer_type_for_sellers();


-- Un vendedor solo puede asociar un pedido a un cliente de su propia cartera.
drop policy if exists "orders_seller_create" on public.orders;
create policy "orders_seller_create" on public.orders
  for insert to authenticated
  with check (
    public.is_admin()
    or (
      created_by = auth.uid()
      and status = 'pedido_tomado'
      and source = 'app'
      and (
        customer_id is null
        or exists (
          select 1
          from public.customers c
          where c.id = customer_id
            and c.created_by = auth.uid()
        )
      )
    )
  );

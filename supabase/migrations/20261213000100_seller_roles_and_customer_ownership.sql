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

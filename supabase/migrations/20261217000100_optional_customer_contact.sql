-- Permitir registrar clientes sin teléfono.
alter table public.customers
  alter column phone drop not null;

-- Si no se informa teléfono, detectar duplicados por nombre.
-- Si se informa, exigir coincidencia de nombre y teléfono normalizado.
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
      and (
        nullif(regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g'), '') is null
        or regexp_replace(coalesce(c.phone, ''), '[^0-9]', '', 'g')
          = regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g')
      )
  );
$$;

revoke all on function public.customer_duplicate_exists(text, text) from public;
grant execute on function public.customer_duplicate_exists(text, text) to authenticated;

-- Lácteos La Unión
-- Cobros / Cuentas por cobrar.
-- Registra cobros aplicados manualmente a pedidos de comercios entregados
-- y a contrafactura. No permite saldos a favor ni imputaciones superiores
-- al saldo pendiente de cada pedido.

create table if not exists public.customer_receipts (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id) on delete restrict,
  occurred_on date not null default current_date,
  amount numeric(14,2) not null check (amount > 0),
  payment_method text not null
    check (payment_method in ('efectivo', 'transferencia', 'otros')),
  account_id uuid not null references public.financial_accounts(id) on delete restrict,
  notes text not null default '',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists customer_receipts_customer_date_idx
  on public.customer_receipts(customer_id, occurred_on desc);

create table if not exists public.customer_receipt_allocations (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.customer_receipts(id) on delete restrict,
  order_id uuid not null references public.orders(id) on delete restrict,
  amount numeric(14,2) not null check (amount > 0),
  created_at timestamptz not null default now(),
  unique (receipt_id, order_id)
);

create index if not exists customer_receipt_allocations_order_idx
  on public.customer_receipt_allocations(order_id);

alter table public.financial_transactions
  add column if not exists source_receipt_id uuid
  references public.customer_receipts(id) on delete restrict;

create unique index if not exists financial_transactions_source_receipt_uidx
  on public.financial_transactions(source_receipt_id)
  where source_receipt_id is not null;

alter table public.customer_receipts enable row level security;
alter table public.customer_receipt_allocations enable row level security;

drop policy if exists "customer_receipts_admin_only" on public.customer_receipts;
create policy "customer_receipts_admin_only" on public.customer_receipts
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "customer_receipt_allocations_admin_only" on public.customer_receipt_allocations;
create policy "customer_receipt_allocations_admin_only" on public.customer_receipt_allocations
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

create or replace function public.register_customer_receipt(
  p_customer_id uuid,
  p_occurred_on date,
  p_amount numeric,
  p_payment_method text,
  p_account_id uuid,
  p_allocations jsonb,
  p_notes text default ''
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_receipt_id uuid;
  v_order_id uuid;
  v_allocation_amount numeric(14,2);
  v_allocated_total numeric(14,2) := 0;
  v_remaining numeric(14,2);
  v_order_total numeric(14,2);
  v_customer_type text;
  v_created_by uuid := auth.uid();
  v_allocation jsonb;
begin
  if not public.is_admin() then
    raise exception 'No tenés permisos para registrar cobros.';
  end if;

  if p_amount is null or p_amount <= 0 then
    raise exception 'El importe del cobro debe ser mayor que cero.';
  end if;

  if p_payment_method not in ('efectivo', 'transferencia', 'otros') then
    raise exception 'El medio de pago no es válido.';
  end if;

  if p_allocations is null or jsonb_typeof(p_allocations) <> 'array'
     or jsonb_array_length(p_allocations) = 0 then
    raise exception 'Seleccioná al menos un pedido para imputar el cobro.';
  end if;

  select customer_type into v_customer_type
  from public.customers
  where id = p_customer_id
  for share;

  if not found or v_customer_type <> 'comercio' then
    raise exception 'El cobro debe corresponder a un comercio existente.';
  end if;

  if not exists (
    select 1 from public.financial_accounts
    where id = p_account_id and active = true
  ) then
    raise exception 'Seleccioná una cuenta activa de destino.';
  end if;

  for v_allocation in select value from jsonb_array_elements(p_allocations)
  loop
    v_order_id := (v_allocation->>'order_id')::uuid;
    v_allocation_amount := (v_allocation->>'amount')::numeric;

    if v_allocation_amount is null or v_allocation_amount <= 0 then
      raise exception 'Cada importe imputado debe ser mayor que cero.';
    end if;

    select total into v_order_total
    from public.orders
    where id = v_order_id
      and customer_id = p_customer_id
      and payment_method = 'contrafactura'
      and status = 'pedido_entregado'
    for update;

    if not found then
      raise exception 'Uno de los pedidos seleccionados no corresponde a este comercio o no está entregado a contrafactura.';
    end if;

    select greatest(v_order_total - coalesce(sum(a.amount), 0), 0)
      into v_remaining
    from public.customer_receipt_allocations a
    where a.order_id = v_order_id;

    if v_allocation_amount > v_remaining then
      raise exception 'El importe imputado supera el saldo pendiente de uno de los pedidos.';
    end if;

    v_allocated_total := v_allocated_total + v_allocation_amount;
  end loop;

  if round(v_allocated_total, 2) <> round(p_amount, 2) then
    raise exception 'El total del cobro debe coincidir exactamente con la suma imputada a los pedidos. No se admiten saldos a favor.';
  end if;

  insert into public.customer_receipts (
    customer_id, occurred_on, amount, payment_method, account_id, notes, created_by
  ) values (
    p_customer_id, coalesce(p_occurred_on, current_date), p_amount,
    p_payment_method, p_account_id, coalesce(p_notes, ''), v_created_by
  ) returning id into v_receipt_id;

  for v_allocation in select value from jsonb_array_elements(p_allocations)
  loop
    insert into public.customer_receipt_allocations(receipt_id, order_id, amount)
    values (
      v_receipt_id,
      (v_allocation->>'order_id')::uuid,
      (v_allocation->>'amount')::numeric
    );
  end loop;

  insert into public.financial_transactions (
    account_id, transaction_type, occurred_on, amount, category,
    description, notes, source_receipt_id, created_by
  ) values (
    p_account_id, 'income', coalesce(p_occurred_on, current_date), p_amount,
    'Cobro a cliente',
    'Cobro recibido de ' || (select name from public.customers where id = p_customer_id),
    coalesce(p_notes, '') || ' · Medio de pago: ' || p_payment_method,
    v_receipt_id, v_created_by
  );

  return v_receipt_id;
end;
$$;

revoke all on function public.register_customer_receipt(uuid, date, numeric, text, uuid, jsonb, text) from public;
grant execute on function public.register_customer_receipt(uuid, date, numeric, text, uuid, jsonb, text) to authenticated;

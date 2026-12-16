-- Lácteos La Unión
-- Administración: cuentas financieras y garantías comerciales.
-- Ejecutar en Supabase SQL Editor antes de habilitar el módulo en Gestión.
-- No modifica pedidos, productos, clientes ni saldos existentes.

create table if not exists public.financial_accounts (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  account_type text not null check (account_type in ('cash', 'bank', 'wallet')),
  institution text not null default '',
  holder_name text not null default '',
  exclusive_business_use boolean not null default true,
  currency text not null default 'ARS',
  opening_balance numeric(14,2),
  opening_balance_status text not null default 'pending'
    check (opening_balance_status in ('pending', 'confirmed')),
  opening_balance_checked_at timestamptz,
  active boolean not null default true,
  notes text not null default '',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint financial_accounts_opening_balance_check
    check (
      (opening_balance_status = 'pending' and opening_balance is null)
      or
      (opening_balance_status = 'confirmed' and opening_balance is not null and opening_balance >= 0)
    )
);

create table if not exists public.financial_transactions (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references public.financial_accounts(id) on delete restrict,
  transaction_type text not null check (transaction_type in (
    'income', 'expense', 'transfer_in', 'transfer_out',
    'capital_contribution', 'partner_withdrawal'
  )),
  occurred_on date not null default current_date,
  amount numeric(14,2) not null check (amount > 0),
  category text not null default '',
  description text not null,
  notes text not null default '',
  source_order_id uuid unique references public.orders(id) on delete restrict,
  transfer_group_id uuid,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists financial_transactions_account_date_idx
  on public.financial_transactions(account_id, occurred_on desc);
create index if not exists financial_transactions_type_date_idx
  on public.financial_transactions(transaction_type, occurred_on desc);

create table if not exists public.supplier_guarantees (
  id uuid primary key default gen_random_uuid(),
  reference_code text not null unique,
  supplier_name text not null,
  amount numeric(14,2) not null check (amount > 0),
  delivered_on date not null,
  payment_method text not null,
  source_account_id uuid not null references public.financial_accounts(id) on delete restrict,
  account_holder_snapshot text not null default '',
  status text not null default 'active'
    check (status in ('active', 'returned', 'applied')),
  resolved_on date,
  notes text not null default '',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create index if not exists supplier_guarantees_supplier_date_idx
  on public.supplier_guarantees(supplier_name, delivered_on desc);

-- Las tablas financieras son exclusivamente administrativas.
alter table public.financial_accounts enable row level security;
alter table public.financial_transactions enable row level security;
alter table public.supplier_guarantees enable row level security;

drop policy if exists "financial_accounts_admin_only" on public.financial_accounts;
create policy "financial_accounts_admin_only" on public.financial_accounts
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "financial_transactions_admin_only" on public.financial_transactions;
create policy "financial_transactions_admin_only" on public.financial_transactions
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

drop policy if exists "supplier_guarantees_admin_only" on public.supplier_guarantees;
create policy "supplier_guarantees_admin_only" on public.supplier_guarantees
  for all to authenticated
  using (public.is_admin())
  with check (public.is_admin());

-- Cuenta de uso exclusivo del negocio. No se inventa saldo de apertura.
insert into public.financial_accounts (
  code, name, account_type, institution, holder_name,
  exclusive_business_use, currency, opening_balance,
  opening_balance_status, notes
)
values (
  'galicia-la-union',
  'Banco Galicia',
  'bank',
  'Banco Galicia',
  'Gimeno Elisabet',
  true,
  'ARS',
  null,
  'pending',
  'Cuenta de titularidad de Gimeno Elisabet, destinada exclusivamente a movimientos de Lácteos La Unión.'
)
on conflict (code) do update set
  name = excluded.name,
  account_type = excluded.account_type,
  institution = excluded.institution,
  holder_name = excluded.holder_name,
  exclusive_business_use = excluded.exclusive_business_use,
  currency = excluded.currency,
  notes = excluded.notes;

-- Garantía recuperable: se conserva fuera de los gastos y no altera el saldo
-- bancario hasta que se conozca y registre correctamente el saldo de apertura.
insert into public.supplier_guarantees (
  reference_code, supplier_name, amount, delivered_on, payment_method,
  source_account_id, account_holder_snapshot, status, notes
)
select
  'MORICONI-GARANTIA-20261210',
  'Moriconi',
  3000000.00,
  date '2026-12-10',
  'transferencia bancaria',
  a.id,
  'Gimeno Elisabet',
  'active',
  'Garantía comercial entregada antes del pedido N.º 1. Es recuperable; no constituye gasto ni compra de mercadería.'
from public.financial_accounts a
where a.code = 'galicia-la-union'
on conflict (reference_code) do nothing;

-- La tabla de transacciones queda vacía: la garantía no se registra como
-- egreso operativo ni se descuenta de un saldo de apertura todavía desconocido.

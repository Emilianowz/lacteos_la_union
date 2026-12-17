-- Lácteos La Unión
-- Regularización de saldo inicial y aportes directos aplicados a garantía.
-- Los fondos no ingresaron a una cuenta bancaria del negocio.

alter table public.financial_accounts
  drop constraint if exists financial_accounts_account_type_check;
alter table public.financial_accounts
  add constraint financial_accounts_account_type_check
  check (account_type in ('cash', 'bank', 'wallet', 'clearing'));

alter table public.financial_transactions
  drop constraint if exists financial_transactions_transaction_type_check;
alter table public.financial_transactions
  add constraint financial_transactions_transaction_type_check
  check (transaction_type in (
    'income', 'expense', 'transfer_in', 'transfer_out',
    'capital_contribution', 'partner_withdrawal', 'guarantee_delivery'
  ));

alter table public.financial_transactions
  add column if not exists reference_code text;

create unique index if not exists financial_transactions_reference_code_uidx
  on public.financial_transactions(reference_code)
  where reference_code is not null;

-- La cuenta Galicia abrió con saldo cero. No se registra allí la garantía,
-- porque el pago se hizo desde una cuenta personal.
update public.financial_accounts
set opening_balance = 0,
    opening_balance_status = 'confirmed',
    opening_balance_checked_at = now(),
    notes = 'Cuenta de uso exclusivo del negocio. Saldo confirmado al momento de apertura: ARS 0.',
    updated_at = now()
where code = 'galicia-la-union';

-- Cuenta de compensación: documenta aportes aplicados directamente a la garantía.
-- No representa efectivo ni una cuenta bancaria disponible del negocio.
insert into public.financial_accounts (
  code, name, account_type, institution, holder_name,
  exclusive_business_use, currency, opening_balance,
  opening_balance_status, active, notes
)
values (
  'aportes-directos-garantia',
  'Aportes directos aplicados a garantía',
  'clearing',
  'Operación fuera de cuentas del negocio',
  'Socios de Lácteos La Unión',
  true,
  'ARS',
  0,
  'confirmed',
  true,
  'Cuenta de compensación contable. Los fondos fueron transferidos entre cuentas personales y pagados directamente a Moriconi; no constituyen saldo bancario disponible.'
)
on conflict (code) do update set
  name = excluded.name,
  account_type = excluded.account_type,
  institution = excluded.institution,
  holder_name = excluded.holder_name,
  notes = excluded.notes,
  updated_at = now();

-- Dos aportes definitivos de capital, realizados el 10/12/2026.
insert into public.financial_transactions (
  account_id, transaction_type, occurred_on, amount, category,
  description, notes, reference_code
)
select a.id, 'capital_contribution', date '2026-12-10', 1500000,
       'Aporte de capital', 'Aporte definitivo de socio aplicado directamente a la garantía de Moriconi',
       'Transferencia desde la cuenta personal del socio a Rodrigo; no ingresó a una cuenta bancaria del negocio.',
       'APORTE-SOCIO-20261210-1500000'
from public.financial_accounts a
where a.code = 'aportes-directos-garantia'
on conflict (reference_code) where reference_code is not null do nothing;

insert into public.financial_transactions (
  account_id, transaction_type, occurred_on, amount, category,
  description, notes, reference_code
)
select a.id, 'capital_contribution', date '2026-12-10', 1500000,
       'Aporte de capital', 'Aporte definitivo de Rodrigo Chiodin aplicado directamente a la garantía de Moriconi',
       'Aporte desde la cuenta personal de Rodrigo Chiodin; el pago al proveedor se realizó desde esa misma cuenta.',
       'APORTE-RODRIGO-20261210-1500000'
from public.financial_accounts a
where a.code = 'aportes-directos-garantia'
on conflict (reference_code) where reference_code is not null do nothing;

-- Aplicación de los fondos a la garantía recuperable, no a un gasto operativo.
insert into public.financial_transactions (
  account_id, transaction_type, occurred_on, amount, category,
  description, notes, reference_code
)
select a.id, 'guarantee_delivery', date '2026-12-10', 3000000,
       'Garantía comercial', 'Entrega de garantía comercial a Moriconi a nombre de Lácteos La Unión',
       'Transferencia realizada por Rodrigo Chiodin desde su cuenta personal. La garantía es un activo recuperable.',
       'GARANTIA-MORICONI-ENTREGA-20261210'
from public.financial_accounts a
where a.code = 'aportes-directos-garantia'
on conflict (reference_code) where reference_code is not null do nothing;

-- Asociar la garantía existente a la cuenta de compensación, no a Banco Galicia.
update public.supplier_guarantees
set source_account_id = a.id,
    notes = 'Garantía comercial de ARS 3.000.000 entregada el 10/12/2026 a nombre de Lácteos La Unión. Se pagó desde la cuenta personal de Rodrigo con aportes definitivos de capital de dos socios por ARS 1.500.000 cada uno: uno del otro socio y otro de Rodrigo Chiodin.'
from public.financial_accounts a
where a.code = 'aportes-directos-garantia'
  and supplier_guarantees.reference_code = 'MORICONI-GARANTIA-20261210';

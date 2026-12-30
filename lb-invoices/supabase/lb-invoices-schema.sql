-- LB Invoices: isolated tables only. Existing FawziNet tables and customer records are not modified.
create table if not exists public.lb_customers (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  name text not null,
  phone text,
  monthly_fee numeric(12,2) not null default 0 check (monthly_fee >= 0),
  due_day smallint not null default 1 check (due_day between 1 and 28),
  created_at timestamptz not null default now(),
  unique(owner_id, id)
);
create table if not exists public.lb_invoices (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  customer_id uuid not null references public.lb_customers(id) on delete restrict,
  invoice_number text not null,
  issue_date date not null default current_date,
  due_date date not null,
  amount numeric(12,2) not null check (amount > 0),
  paid_amount numeric(12,2) not null default 0 check (paid_amount >= 0 and paid_amount <= amount),
  created_at timestamptz not null default now(),
  unique(owner_id, invoice_number),
  unique(owner_id, id),
  unique(owner_id, id, customer_id),
  foreign key (owner_id, customer_id) references public.lb_customers(owner_id, id) on delete restrict
);
create table if not exists public.lb_payments (
  id uuid primary key default gen_random_uuid(),
  owner_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  invoice_id uuid not null references public.lb_invoices(id) on delete restrict,
  customer_id uuid not null references public.lb_customers(id) on delete restrict,
  amount numeric(12,2) not null check (amount > 0),
  payment_method text not null default 'cash' check (payment_method in ('cash','wish_money','other')),
  paid_at date not null default current_date,
  created_at timestamptz not null default now(),
  foreign key (owner_id, invoice_id) references public.lb_invoices(owner_id, id) on delete restrict,
  foreign key (owner_id, invoice_id, customer_id) references public.lb_invoices(owner_id, id, customer_id) on delete restrict,
  foreign key (owner_id, customer_id) references public.lb_customers(owner_id, id) on delete restrict
);
create index if not exists lb_invoices_owner_due_idx on public.lb_invoices(owner_id,due_date);
create index if not exists lb_invoices_customer_idx on public.lb_invoices(customer_id);
create index if not exists lb_payments_invoice_idx on public.lb_payments(invoice_id);
alter table public.lb_customers enable row level security;
alter table public.lb_invoices enable row level security;
alter table public.lb_payments enable row level security;
drop policy if exists lb_customers_owner_all on public.lb_customers;
create policy lb_customers_owner_all on public.lb_customers for all to authenticated using ((select auth.uid())=owner_id) with check ((select auth.uid())=owner_id);
drop policy if exists lb_invoices_owner_all on public.lb_invoices;
create policy lb_invoices_owner_all on public.lb_invoices for all to authenticated using ((select auth.uid())=owner_id) with check ((select auth.uid())=owner_id);
drop policy if exists lb_payments_owner_all on public.lb_payments;
drop policy if exists lb_payments_owner_select on public.lb_payments;
drop policy if exists lb_payments_owner_insert on public.lb_payments;
create policy lb_payments_owner_select on public.lb_payments for select to authenticated using ((select auth.uid())=owner_id);
create policy lb_payments_owner_insert on public.lb_payments for insert to authenticated with check ((select auth.uid())=owner_id);
grant select,insert,update,delete on public.lb_customers,public.lb_invoices to authenticated;
grant select,insert on public.lb_payments to authenticated;
revoke update,delete on public.lb_payments from authenticated;

create or replace function public.lb_recalculate_invoice_paid()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  update public.lb_invoices i
     set paid_amount = coalesce((select sum(p.amount) from public.lb_payments p where p.invoice_id = i.id),0)
   where i.id = new.invoice_id and i.owner_id = (select auth.uid());
  return new;
end;
$$;
drop trigger if exists lb_payment_recalculate on public.lb_payments;
create trigger lb_payment_recalculate after insert on public.lb_payments
for each row execute function public.lb_recalculate_invoice_paid();

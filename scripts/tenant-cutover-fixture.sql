-- Disposable PostgreSQL fixture approximating the Supabase schemas needed by tenancy cutover.
create role anon nologin;
create role authenticated nologin;
create role service_role nologin bypassrls;

create schema auth;
create table auth.users (
  id uuid primary key,
  email text unique,
  email_confirmed_at timestamptz
);
create or replace function auth.uid()
returns uuid language sql stable
as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema auth to anon,authenticated,service_role;
grant execute on function auth.uid() to anon,authenticated,service_role;

create table public.collectors (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  auth_user_id uuid unique,
  login_email text unique
);
create table public.services (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  price numeric not null default 0,
  is_active boolean default true,
  created_at timestamptz default now()
);
create table public.customers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text,
  address text,
  notes text,
  is_active boolean default true,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  collection_day integer check(collection_day between 1 and 31),
  collector_id uuid references public.collectors(id) on delete set null,
  whatsapp_opt_out boolean not null default false
);
create table public.customer_services (
  id uuid primary key default gen_random_uuid(),
  customer_id uuid not null references public.customers(id),
  service_id uuid references public.services(id),
  service_name text not null,
  price numeric not null,
  created_at timestamptz default now()
);
create table public.invoices (
  id uuid primary key default gen_random_uuid(),
  invoice_number text not null unique,
  customer_id uuid not null references public.customers(id),
  invoice_date date default current_date,
  due_date date,
  items jsonb default '[]'::jsonb,
  subtotal numeric not null default 0 check(subtotal>=0),
  discount_amount numeric not null default 0 check(discount_amount>=0),
  fee numeric not null default 0 check(fee>=0),
  total numeric generated always as ((subtotal-discount_amount)+fee) stored,
  amount_paid numeric not null default 0 check(amount_paid>=0),
  status text not null default 'unpaid' check(status in ('unpaid','partial','paid')),
  notes text,
  created_at timestamptz default now(),
  updated_at timestamptz default now(),
  check(discount_amount<=subtotal)
);
create table public.invoice_items (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id) on delete cascade,
  service_name text not null,
  price numeric not null
);
create table public.payments (
  id uuid primary key default gen_random_uuid(),
  receipt_number text not null unique,
  invoice_id uuid not null references public.invoices(id),
  amount numeric not null check(amount>0),
  payment_date timestamptz default now(),
  method text default 'cash',
  notes text,
  created_at timestamptz default now(),
  collector_id uuid references public.collectors(id) on delete set null
);
create table public.receipts (
  id uuid primary key default gen_random_uuid(),
  invoice_id uuid not null references public.invoices(id),
  customer_id uuid not null references public.customers(id),
  customer_name text not null,
  amount numeric not null check(amount>0),
  method text not null,
  receipt_date date default current_date,
  created_at timestamptz default now()
);
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  description text not null,
  amount numeric not null check(amount>0),
  expense_date date default current_date,
  created_at timestamptz default now()
);
create table public.collector_wallet_transactions (
  id uuid primary key default gen_random_uuid(),
  collector_id uuid not null references public.collectors(id) on delete restrict,
  transaction_type text not null check(transaction_type in ('collection','settlement','adjustment')),
  amount numeric not null check(amount<>0),
  payment_id uuid references public.payments(id) on delete set null,
  notes text,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);
create table public.whatsapp_broadcast_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null default '',
  phone text not null,
  message text not null,
  status text not null check(status in ('queued','sent','failed')),
  error_message text,
  meta_message_id text,
  sent_at timestamptz,
  created_at timestamptz not null default now()
);

insert into auth.users(id,email,email_confirmed_at) values
 ('f4de7792-3589-4882-a033-3791fd4d7a9d','fkawekji@gmail.com',now()),
 ('aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','second-admin@example.test',now()),
 ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','second-collector@example.test',now());

insert into public.collectors(id,name,is_active)
values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','FawziNet Collector',true);
insert into public.services(id,name,price)
values ('cccccccc-cccc-4ccc-8ccc-cccccccccccc','Internet 10G',30);
insert into public.customers(id,name,collector_id)
values ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','FawziNet Customer','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb');
insert into public.customer_services(customer_id,service_id,service_name,price)
values ('dddddddd-dddd-4ddd-8ddd-dddddddddddd','cccccccc-cccc-4ccc-8ccc-cccccccccccc','Internet 10G',30);
insert into public.invoices(id,invoice_number,customer_id,subtotal,amount_paid,status)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','FZ-0001','dddddddd-dddd-4ddd-8ddd-dddddddddddd',30,0,'unpaid');
insert into public.invoice_items(invoice_id,service_name,price)
values ('eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee','Internet 10G',30);
insert into public.payments(id,receipt_number,invoice_id,amount)
values ('ffffffff-ffff-4fff-8fff-ffffffffffff','REC-0001','eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee',5);
insert into public.expenses(description,amount) values ('Generator',10);
insert into public.collector_wallet_transactions(collector_id,transaction_type,amount,payment_id)
values ('bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb','collection',5,'ffffffff-ffff-4fff-8fff-ffffffffffff');
insert into public.whatsapp_broadcast_logs(user_id,customer_id,phone,message,status)
values ('f4de7792-3589-4882-a033-3791fd4d7a9d','dddddddd-dddd-4ddd-8ddd-dddddddddddd','00000000','fixture','queued');

grant usage on schema public to authenticated,service_role;
grant select,insert,update,delete on all tables in schema public to authenticated,service_role;

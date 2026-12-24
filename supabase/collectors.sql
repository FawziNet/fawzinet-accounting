-- FAWZINET ACCOUNTING: collectors support
create table if not exists public.collectors (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  phone text,
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

alter table public.customers
  add column if not exists collector_id uuid
  references public.collectors(id) on delete set null;

alter table public.collectors enable row level security;

drop policy if exists fawzinet_admin_only on public.collectors;
create policy fawzinet_admin_only
  on public.collectors
  for all
  to authenticated
  using (true)
  with check (true);

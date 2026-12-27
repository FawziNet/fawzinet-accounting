-- Hypersender WhatsApp delivery log
create table if not exists public.whatsapp_broadcast_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null default '',
  phone text not null,
  message text not null,
  status text not null check (status in ('queued', 'sent', 'failed')),
  error_message text,
  meta_message_id text,
  sent_at timestamptz,
  created_at timestamptz not null default now()
);

alter table public.whatsapp_broadcast_logs
  drop constraint if exists whatsapp_broadcast_logs_status_check;
alter table public.whatsapp_broadcast_logs
  add constraint whatsapp_broadcast_logs_status_check
  check (status in ('queued', 'sent', 'failed'));

create index if not exists whatsapp_broadcast_logs_created_at_idx
  on public.whatsapp_broadcast_logs (created_at desc);
create index if not exists whatsapp_broadcast_logs_customer_id_idx
  on public.whatsapp_broadcast_logs (customer_id);

alter table public.whatsapp_broadcast_logs enable row level security;
grant select, insert on table public.whatsapp_broadcast_logs to authenticated;

drop policy if exists whatsapp_broadcast_logs_select_own on public.whatsapp_broadcast_logs;
drop policy if exists whatsapp_broadcast_logs_insert_own on public.whatsapp_broadcast_logs;
create policy whatsapp_broadcast_logs_select_own
  on public.whatsapp_broadcast_logs for select to authenticated
  using (auth.uid() = user_id);
create policy whatsapp_broadcast_logs_insert_own
  on public.whatsapp_broadcast_logs for insert to authenticated
  with check (auth.uid() = user_id);

comment on table public.whatsapp_broadcast_logs is
  'FawziNet Hypersender WhatsApp send attempts and provider acceptance status.';

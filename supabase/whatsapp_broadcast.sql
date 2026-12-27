-- Fawzinet WhatsApp Broadcast delivery log
-- Run once in Supabase SQL Editor.

create table if not exists public.whatsapp_broadcast_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  customer_id uuid references public.customers(id) on delete set null,
  customer_name text not null default '',
  phone text not null,
  message text not null,
  status text not null check (status in ('sent', 'failed')),
  error_message text,
  meta_message_id text,
  sent_at timestamptz,
  created_at timestamptz not null default now()
);

create index if not exists whatsapp_broadcast_logs_created_at_idx
  on public.whatsapp_broadcast_logs (created_at desc);
create index if not exists whatsapp_broadcast_logs_customer_id_idx
  on public.whatsapp_broadcast_logs (customer_id);

alter table public.whatsapp_broadcast_logs enable row level security;

-- PostgREST table privileges are separate from RLS policies.
grant select, insert on table public.whatsapp_broadcast_logs to authenticated;

DO $$
BEGIN
  EXECUTE 'DROP POLICY IF EXISTS whatsapp_broadcast_logs_select_own ON public.whatsapp_broadcast_logs';
  EXECUTE 'DROP POLICY IF EXISTS whatsapp_broadcast_logs_insert_own ON public.whatsapp_broadcast_logs';
  EXECUTE 'DROP POLICY IF EXISTS fawzinet_admin_all_whatsapp_logs ON public.whatsapp_broadcast_logs';

  IF to_regprocedure('public.is_fawzinet_admin()') IS NOT NULL THEN
    EXECUTE 'CREATE POLICY fawzinet_admin_all_whatsapp_logs ON public.whatsapp_broadcast_logs FOR ALL TO authenticated USING (public.is_fawzinet_admin()) WITH CHECK (public.is_fawzinet_admin())';
  ELSE
    EXECUTE 'CREATE POLICY whatsapp_broadcast_logs_select_own ON public.whatsapp_broadcast_logs FOR SELECT TO authenticated USING (auth.uid() = user_id)';
    EXECUTE 'CREATE POLICY whatsapp_broadcast_logs_insert_own ON public.whatsapp_broadcast_logs FOR INSERT TO authenticated WITH CHECK (auth.uid() = user_id)';
  END IF;
END $$;

comment on table public.whatsapp_broadcast_logs is
  'Per-recipient manual WhatsApp Business broadcast attempts and Meta API outcomes.';

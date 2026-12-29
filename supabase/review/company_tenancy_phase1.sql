-- REVIEW DRAFT ONLY — DO NOT APPLY TO PRODUCTION.
-- ISPInvoices company-tenancy Phase 1 (additive foundation).
--
-- Purpose:
--   1) Add a private company / membership / platform-support data model.
--   2) Add nullable company_id columns to every currently inventoried tenant table.
--   3) Leave existing policies, data, triggers, functions, and Auth users untouched.
--
-- This file is intentionally stored outside supabase/migrations. It has NOT been
-- run against the live project and must first be tested in a disposable Supabase
-- project with representative data. Phase 1 does NOT enable tenant isolation.
--
-- Before any production rollout:
--   * create a verified backup;
--   * apply and validate on a disposable project;
--   * backfill all existing FawziNet rows in parent-to-child order;
--   * add/validate composite foreign keys and tenant-scoped unique constraints;
--   * deploy tenant-aware RPCs/Edge Functions;
--   * replace legacy RLS policies atomically and run two-company negative tests.

begin;

-- Fail closed unless an isolated disposable test session explicitly opts in.
do $disposable_only$
begin
  if current_setting('app.allow_disposable_tenant_cutover', true) is distinct from 'true' then
    raise exception 'Refusing tenant schema/cutover outside an explicitly authorized disposable test session';
  end if;
end $disposable_only$;

create schema if not exists private;
revoke all on schema private from public;
revoke all on schema private from anon, authenticated;
grant usage on schema private to authenticated, service_role;

create table if not exists private.companies (
  id uuid primary key default gen_random_uuid(),
  name text not null check (length(btrim(name)) between 2 and 120),
  slug text not null unique check (slug = lower(slug) and slug ~ '^[a-z0-9][a-z0-9-]{1,62}$'),
  status text not null default 'active' check (status in ('active','suspended')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists private.company_memberships (
  id uuid primary key default gen_random_uuid(),
  company_id uuid not null references private.companies(id) on delete restrict,
  user_id uuid not null references auth.users(id) on delete restrict,
  role text not null check (role in ('company_admin','collector','collector_supervisor')),
  is_active boolean not null default true,
  permissions jsonb not null default
    '{"view_only_due_invoices":false,"view_dashboard_values":false,"can_create_invoice":false,"allow_partial_collect":false,"can_create_invoice_with_auto_renew":false,"can_view_transactions_mobile":false,"is_super_collector":false}'::jsonb,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint company_memberships_permissions_shape check (
    jsonb_typeof(permissions) = 'object'
    and permissions ?& array[
      'view_only_due_invoices','view_dashboard_values','can_create_invoice',
      'allow_partial_collect','can_create_invoice_with_auto_renew',
      'can_view_transactions_mobile','is_super_collector'
    ]
    and permissions - array[
      'view_only_due_invoices','view_dashboard_values','can_create_invoice',
      'allow_partial_collect','can_create_invoice_with_auto_renew',
      'can_view_transactions_mobile','is_super_collector'
    ] = '{}'::jsonb
    and jsonb_typeof(permissions->'view_only_due_invoices') = 'boolean'
    and jsonb_typeof(permissions->'view_dashboard_values') = 'boolean'
    and jsonb_typeof(permissions->'can_create_invoice') = 'boolean'
    and jsonb_typeof(permissions->'allow_partial_collect') = 'boolean'
    and jsonb_typeof(permissions->'can_create_invoice_with_auto_renew') = 'boolean'
    and jsonb_typeof(permissions->'can_view_transactions_mobile') = 'boolean'
    and jsonb_typeof(permissions->'is_super_collector') = 'boolean'
  ),
  constraint company_memberships_company_user_key unique(company_id,user_id)
);

-- A login belongs to at most one active ISP company. Historical inactive
-- membership rows may remain for audit, but account sharing across ISPs is denied.
create unique index if not exists company_memberships_one_active_company_per_user
  on private.company_memberships(user_id) where is_active;
create index if not exists company_memberships_company_active_idx
  on private.company_memberships(company_id,is_active,role);

create table if not exists private.platform_roles (
  user_id uuid primary key references auth.users(id) on delete restrict,
  role text not null check (role in ('platform_super_admin')),
  is_active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists private.company_settings (
  company_id uuid primary key references private.companies(id) on delete restrict,
  wish_money_phone text,
  whatsapp_sender_phone text,
  whatsapp_provider_instance text,
  -- Store only a Vault secret name/reference here, never a provider token.
  whatsapp_secret_name text,
  message_templates jsonb not null default '{}'::jsonb
    check (jsonb_typeof(message_templates) = 'object'),
  updated_by uuid references auth.users(id) on delete set null,
  updated_at timestamptz not null default now()
);

create table if not exists private.platform_support_sessions (
  id uuid primary key default gen_random_uuid(),
  platform_user_id uuid not null references auth.users(id) on delete restrict,
  company_id uuid not null references private.companies(id) on delete restrict,
  reason text not null check (length(btrim(reason)) between 10 and 500),
  started_at timestamptz not null default now(),
  expires_at timestamptz not null,
  ended_at timestamptz,
  constraint support_session_max_one_hour check (
    expires_at > started_at and expires_at <= started_at + interval '1 hour'
  ),
  constraint support_session_end_after_start check (ended_at is null or ended_at >= started_at)
);
create index if not exists platform_support_sessions_active_idx
  on private.platform_support_sessions(platform_user_id,company_id,expires_at)
  where ended_at is null;

create table if not exists private.tenant_audit_events (
  id bigint generated always as identity primary key,
  company_id uuid references private.companies(id) on delete restrict,
  actor_user_id uuid references auth.users(id) on delete set null,
  support_session_id uuid references private.platform_support_sessions(id) on delete restrict,
  action text not null,
  target_table text,
  target_id text,
  outcome text not null check (outcome in ('success','denied','failure')),
  reason text,
  metadata jsonb not null default '{}'::jsonb check (jsonb_typeof(metadata) = 'object'),
  created_at timestamptz not null default now()
);
create index if not exists tenant_audit_events_company_time_idx
  on private.tenant_audit_events(company_id,created_at desc);
create index if not exists tenant_audit_events_actor_time_idx
  on private.tenant_audit_events(actor_user_id,created_at desc);

-- Audit records are append-only. Corrections must be represented by a new event.
create or replace function private.reject_audit_event_mutation()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  raise exception 'tenant audit events are append-only';
end;
$$;
revoke all on function private.reject_audit_event_mutation() from public, anon, authenticated;
drop trigger if exists tenant_audit_events_no_mutation on private.tenant_audit_events;
create trigger tenant_audit_events_no_mutation
before update or delete on private.tenant_audit_events
for each row execute function private.reject_audit_event_mutation();

-- Tenant resolver: never accepts company_id from the browser as identity.
create or replace function private.current_company_id()
returns uuid
language sql
stable
security definer
set search_path = ''
as $$
  select m.company_id
  from private.company_memberships m
  join private.companies c on c.id = m.company_id and c.status = 'active'
  where m.user_id = (select auth.uid()) and m.is_active
  limit 1;
$$;

create or replace function private.is_platform_super_admin()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.platform_roles r
    where r.user_id = (select auth.uid())
      and r.role = 'platform_super_admin'
      and r.is_active
  );
$$;

create or replace function private.has_active_support_session(p_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.is_platform_super_admin() and exists (
    select 1 from private.platform_support_sessions s
    where s.platform_user_id = (select auth.uid())
      and s.company_id = p_company_id
      and s.ended_at is null
      and s.expires_at > now()
  );
$$;

create or replace function private.can_access_company(p_company_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_company_id is not null and (
    private.current_company_id() = p_company_id
    or private.has_active_support_session(p_company_id)
  );
$$;

create or replace function private.has_company_role(p_company_id uuid, p_roles text[])
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from private.company_memberships m
    join private.companies c on c.id = m.company_id and c.status = 'active'
    where m.user_id = (select auth.uid())
      and m.company_id = p_company_id
      and m.is_active
      and m.role = any(p_roles)
  );
$$;

create or replace function private.has_collector_permission(p_company_id uuid, p_permission text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select p_permission = any(array[
    'view_only_due_invoices','view_dashboard_values','can_create_invoice',
    'allow_partial_collect','can_create_invoice_with_auto_renew',
    'can_view_transactions_mobile','is_super_collector'
  ]) and exists (
    select 1 from private.company_memberships m
    join private.companies c on c.id = m.company_id and c.status = 'active'
    where m.user_id = (select auth.uid())
      and m.company_id = p_company_id
      and m.is_active
      and m.role in ('collector','collector_supervisor')
      and coalesce((m.permissions->>p_permission)::boolean,false)
  );
$$;

revoke all on function private.current_company_id() from public, anon;
revoke all on function private.is_platform_super_admin() from public, anon;
revoke all on function private.has_active_support_session(uuid) from public, anon;
revoke all on function private.can_access_company(uuid) from public, anon;
revoke all on function private.has_company_role(uuid,text[]) from public, anon;
revoke all on function private.has_collector_permission(uuid,text) from public, anon;
grant execute on function private.current_company_id() to authenticated;
grant execute on function private.is_platform_super_admin() to authenticated;
grant execute on function private.has_active_support_session(uuid) to authenticated;
grant execute on function private.can_access_company(uuid) to authenticated;
grant execute on function private.has_company_role(uuid,text[]) to authenticated;
grant execute on function private.has_collector_permission(uuid,text) to authenticated;

alter table private.companies enable row level security;
alter table private.company_memberships enable row level security;
alter table private.platform_roles enable row level security;
alter table private.company_settings enable row level security;
alter table private.platform_support_sessions enable row level security;
alter table private.tenant_audit_events enable row level security;
revoke all on all tables in schema private from public, anon, authenticated;
grant all on all tables in schema private to service_role;
-- Even the server role cannot rewrite or truncate the audit trail.
revoke update, delete, truncate on private.tenant_audit_events from service_role;

-- Nullable expansion only. Existing rows remain untouched and keep working
-- under the current single-tenant policies until the later enforcement phase.
do $$
declare
  t text;
  tables text[] := array[
    'customers','customer_services','services','collectors','invoices',
    'invoice_items','payments','receipts','expenses',
    'collector_wallet_transactions','whatsapp_broadcast_logs'
  ];
begin
  foreach t in array tables loop
    execute format('alter table public.%I add column if not exists company_id uuid',t);
    if not exists (
      select 1 from pg_constraint
      where conname = t || '_company_id_fkey'
        and conrelid = format('public.%I',t)::regclass
    ) then
      execute format(
        'alter table public.%I add constraint %I foreign key (company_id) references private.companies(id) not valid',
        t, t || '_company_id_fkey'
      );
    end if;
    execute format('create index if not exists %I on public.%I(company_id)', 'idx_' || t || '_company_id', t);
  end loop;
end;
$$;

comment on schema private is 'Non-Data-API ISPInvoices tenancy and platform authorization records.';
comment on table private.company_memberships is 'One active ISP company per Auth login; permissions are seven allowlisted default-deny capabilities.';
comment on table private.platform_support_sessions is 'Time-limited, reason-recorded platform access to one company; requires explicit session.';
comment on table private.tenant_audit_events is 'Append-only audit trail for tenant and platform support actions.';

commit;

-- REVIEW-ONLY CUTOVER DRAFT — DO NOT APPLY TO PRODUCTION.
-- Requires company_tenancy_phase1.sql first, then disposable-database validation.
-- This file intentionally remains outside supabase/migrations.
-- It backfills the current FawziNet dataset into one tenant, installs tenant RLS,
-- and adds composite tenant foreign keys. No second ISP is provisioned by this file.

begin;

-- Fail closed unless an isolated disposable test session explicitly opts in.
do $disposable_only$
begin
  if current_setting('app.allow_disposable_tenant_cutover', true) is distinct from 'true' then
    raise exception 'Refusing tenant schema/cutover outside an explicitly authorized disposable test session';
  end if;
end $disposable_only$;

-- Bootstrap the existing FawziNet owner as platform owner + FawziNet company admin.
-- Identity is copied from the currently deployed is_fawzinet_admin() predicate.
insert into private.companies(name,slug,status)
values ('FawziNet','fawzinet','active')
on conflict (slug) do update set name=excluded.name
returning id;

-- Resolve company deterministically for this transaction.
create temporary table _fawzinet_tenant_bootstrap on commit drop as
select id as company_id from private.companies where slug='fawzinet';

do $bootstrap$
declare v_company uuid;
begin
  select company_id into strict v_company from _fawzinet_tenant_bootstrap;
  if not exists (
    select 1 from auth.users
    where id='f4de7792-3589-4882-a033-3791fd4d7a9d'::uuid
      and lower(email)='fkawekji@gmail.com' and email_confirmed_at is not null
  ) then
    raise exception 'Verified existing FawziNet owner identity was not found; aborting tenant bootstrap';
  end if;

  insert into private.platform_roles(user_id,role,is_active)
  values ('f4de7792-3589-4882-a033-3791fd4d7a9d'::uuid,'platform_super_admin',true)
  on conflict (user_id) do update set role=excluded.role,is_active=true;

  insert into private.company_memberships(company_id,user_id,role,is_active)
  values (v_company,'f4de7792-3589-4882-a033-3791fd4d7a9d'::uuid,'company_admin',true)
  on conflict (company_id,user_id) do update set role='company_admin',is_active=true;
end $bootstrap$;

insert into private.company_settings(company_id)
select company_id from _fawzinet_tenant_bootstrap
on conflict (company_id) do nothing;
-- Preserve the existing FawziNet payment destination; other ISPs start with their own blank setting.
update private.company_settings
set wish_money_phone='78946047'
where company_id=(select company_id from _fawzinet_tenant_bootstrap)
  and wish_money_phone is null;

-- Backfill the existing single-tenant records without changing their business data.
do $$
declare t text; v_company uuid; v_mismatch bigint;
begin
  select company_id into strict v_company from _fawzinet_tenant_bootstrap;
  foreach t in array array[
    'services','collectors','customers','customer_services','invoices',
    'invoice_items','payments','receipts','expenses',
    'collector_wallet_transactions','whatsapp_broadcast_logs'
  ] loop
    execute format('update public.%I set company_id=$1 where company_id is null',t)
      using v_company;
    execute format('select count(*) from public.%I where company_id is distinct from $1',t)
      into strict v_mismatch using v_company;
    if v_mismatch <> 0 then
      raise exception 'Tenant backfill mismatch detected; rolling back';
    end if;
  end loop;
end $$;

-- Tenant-scoped uniqueness replaces global uniqueness that would otherwise
-- prevent separate ISPs from using the same service/invoice/receipt labels.
alter table public.services drop constraint if exists services_name_key;
create unique index if not exists services_company_name_key on public.services(company_id,name);
alter table public.invoices drop constraint if exists invoices_invoice_number_key;
create unique index if not exists invoices_company_invoice_number_key on public.invoices(company_id,invoice_number);
alter table public.payments drop constraint if exists payments_receipt_number_key;
create unique index if not exists payments_company_receipt_number_key on public.payments(company_id,receipt_number);

-- Composite unique keys are the targets for tenant-safe relationships.
create unique index if not exists customers_company_id_id_key on public.customers(company_id,id);
create unique index if not exists services_company_id_id_key on public.services(company_id,id);
create unique index if not exists collectors_company_id_id_key on public.collectors(company_id,id);
create unique index if not exists invoices_company_id_id_key on public.invoices(company_id,id);
create unique index if not exists payments_company_id_id_key on public.payments(company_id,id);

-- Reject cross-company references even if both UUIDs exist.
alter table public.customers add constraint customers_company_collector_fk
  foreign key(company_id,collector_id) references public.collectors(company_id,id) on delete restrict not valid;
alter table public.customer_services add constraint customer_services_company_customer_fk
  foreign key(company_id,customer_id) references public.customers(company_id,id) on delete cascade not valid;
alter table public.customer_services add constraint customer_services_company_service_fk
  foreign key(company_id,service_id) references public.services(company_id,id) on delete restrict not valid;
alter table public.invoices add constraint invoices_company_customer_fk
  foreign key(company_id,customer_id) references public.customers(company_id,id) on delete restrict not valid;
alter table public.invoice_items add constraint invoice_items_company_invoice_fk
  foreign key(company_id,invoice_id) references public.invoices(company_id,id) on delete cascade not valid;
alter table public.payments add constraint payments_company_invoice_fk
  foreign key(company_id,invoice_id) references public.invoices(company_id,id) on delete restrict not valid;
alter table public.payments add constraint payments_company_collector_fk
  foreign key(company_id,collector_id) references public.collectors(company_id,id) on delete restrict not valid;
alter table public.receipts add constraint receipts_company_customer_fk
  foreign key(company_id,customer_id) references public.customers(company_id,id) on delete restrict not valid;
alter table public.receipts add constraint receipts_company_invoice_fk
  foreign key(company_id,invoice_id) references public.invoices(company_id,id) on delete restrict not valid;
alter table public.collector_wallet_transactions add constraint wallet_company_collector_fk
  foreign key(company_id,collector_id) references public.collectors(company_id,id) on delete restrict not valid;
alter table public.collector_wallet_transactions add constraint wallet_company_payment_fk
  foreign key(company_id,payment_id) references public.payments(company_id,id) on delete restrict not valid;
alter table public.whatsapp_broadcast_logs add constraint whatsapp_logs_company_customer_fk
  foreign key(company_id,customer_id) references public.customers(company_id,id) on delete restrict not valid;

alter table public.customers validate constraint customers_company_collector_fk;
alter table public.customer_services validate constraint customer_services_company_customer_fk;
alter table public.customer_services validate constraint customer_services_company_service_fk;
alter table public.invoices validate constraint invoices_company_customer_fk;
alter table public.invoice_items validate constraint invoice_items_company_invoice_fk;
alter table public.payments validate constraint payments_company_invoice_fk;
alter table public.payments validate constraint payments_company_collector_fk;
alter table public.receipts validate constraint receipts_company_customer_fk;
alter table public.receipts validate constraint receipts_company_invoice_fk;
alter table public.collector_wallet_transactions validate constraint wallet_company_collector_fk;
alter table public.collector_wallet_transactions validate constraint wallet_company_payment_fk;
alter table public.whatsapp_broadcast_logs validate constraint whatsapp_logs_company_customer_fk;

-- Every browser insert inherits the caller's active company. A browser-supplied
-- foreign company_id is rejected. Service-role writes must provide company_id.
create or replace function private.enforce_row_company()
returns trigger language plpgsql set search_path=''
as $$
declare v_company uuid;
begin
  if current_user='service_role' then
    if new.company_id is null then raise exception 'service-role writes must specify company_id'; end if;
    return new;
  end if;
  v_company := private.current_company_id();
  if v_company is null then
    raise exception 'No active ISP company membership';
  end if;
  if tg_op='INSERT' then
    if new.company_id is not null and new.company_id <> v_company
       and not private.has_active_support_session(new.company_id) then
      raise exception 'Cross-company insert denied';
    end if;
    if new.company_id is null then new.company_id := v_company; end if;
  else
    if old.company_id is distinct from new.company_id then
      raise exception 'Company ownership cannot be changed';
    end if;
    if not private.can_access_company(old.company_id) then
      raise exception 'Cross-company update denied';
    end if;
  end if;
  return new;
end $$;
revoke all on function private.enforce_row_company() from public,anon,authenticated;

do $$
declare t text;
begin
  foreach t in array array[
    'services','collectors','customers','customer_services','invoices',
    'invoice_items','payments','receipts','expenses',
    'collector_wallet_transactions','whatsapp_broadcast_logs'
  ] loop
    execute format('drop trigger if exists enforce_company_scope on public.%I',t);
    execute format('create trigger enforce_company_scope before insert or update on public.%I for each row execute function private.enforce_row_company()',t);
    execute format('alter table public.%I alter column company_id set not null',t);
    execute format('alter table public.%I enable row level security',t);
    execute format('alter table public.%I force row level security',t);
  end loop;
end $$;

-- Remove the former FawziNet-wide and collector policies before enabling
-- tenant-only policies. The change is atomic because this script is one transaction.
do $$
declare p record;
begin
  for p in select schemaname,tablename,policyname from pg_policies where schemaname='public'
  loop
    execute format('drop policy %I on %I.%I',p.policyname,p.schemaname,p.tablename);
  end loop;
end $$;

-- Security-definer lookup avoids RLS recursion between customers and invoices.
create or replace function private.collector_can_access_customer(
  p_customer_id uuid,p_company_id uuid,p_due_only boolean default true
) returns boolean language sql stable security definer set search_path=''
as $collector_access$
  select exists (
    select 1 from public.customers c
    join public.collectors col on col.id=c.collector_id and col.company_id=c.company_id
    join private.company_memberships m on m.user_id=col.auth_user_id
      and m.company_id=col.company_id and m.is_active
      and m.role in ('collector','collector_supervisor')
    where c.id=p_customer_id and c.company_id=p_company_id
      and col.auth_user_id=(select auth.uid()) and col.is_active
      and col.company_id=private.current_company_id()
      and (not p_due_only or exists (
        select 1 from public.invoices i where i.customer_id=c.id
          and i.company_id=c.company_id
          and coalesce(i.amount_paid,0)<coalesce(i.total,0)
      ))
  );
$collector_access$;
revoke all on function private.collector_can_access_customer(uuid,uuid,boolean) from public,anon;
grant execute on function private.collector_can_access_customer(uuid,uuid,boolean) to authenticated;

-- Company admins and explicit, time-limited platform support sessions may manage
-- all records in exactly one company. Collectors receive narrowly scoped reads.
do $$
declare t text;
begin
  foreach t in array array[
    'services','collectors','customers','customer_services','invoices',
    'invoice_items','payments','receipts','expenses',
    'collector_wallet_transactions','whatsapp_broadcast_logs'
  ] loop
    execute format(
      'create policy company_admin_manage on public.%I for all to authenticated using (private.has_company_role(company_id,array[''company_admin'']) or private.has_active_support_session(company_id)) with check (private.has_company_role(company_id,array[''company_admin'']) or private.has_active_support_session(company_id))',
      t
    );
  end loop;
end $$;

create policy collector_read_self on public.collectors for select to authenticated
using (company_id=private.current_company_id() and auth_user_id=(select auth.uid()) and is_active);

create policy collector_read_assigned_customers on public.customers for select to authenticated
using (private.collector_can_access_customer(id,company_id,private.has_collector_permission(company_id,'view_only_due_invoices')));

create policy collector_read_assigned_services on public.customer_services for select to authenticated
using (company_id=private.current_company_id() and exists (
  select 1 from public.customers c join public.collectors col
    on col.id=c.collector_id and col.company_id=c.company_id
  where c.id=customer_services.customer_id and c.company_id=customer_services.company_id
    and col.auth_user_id=(select auth.uid()) and col.is_active
));

create policy collector_read_company_services on public.services for select to authenticated
using (company_id=private.current_company_id() and exists (
  select 1 from public.collectors c where c.auth_user_id=(select auth.uid())
    and c.company_id=services.company_id and c.is_active
));

create policy collector_read_assigned_due_invoices on public.invoices for select to authenticated
using (company_id=private.current_company_id()
  and coalesce(amount_paid,0)<coalesce(total,0)
  and private.collector_can_access_customer(customer_id,company_id,private.has_collector_permission(company_id,'view_only_due_invoices')));

create policy collector_read_assigned_invoice_items on public.invoice_items for select to authenticated
using (company_id=private.current_company_id() and exists (
  select 1 from public.invoices i join public.customers c on c.id=i.customer_id and c.company_id=i.company_id
  join public.collectors col on col.id=c.collector_id and col.company_id=c.company_id
  where i.id=invoice_items.invoice_id and i.company_id=invoice_items.company_id
    and col.auth_user_id=(select auth.uid()) and col.is_active
    and coalesce(i.amount_paid,0)<coalesce(i.total,0)
));

create policy collector_read_own_payments on public.payments for select to authenticated
using (company_id=private.current_company_id() and collector_id in (
  select c.id from public.collectors c where c.auth_user_id=(select auth.uid())
    and c.company_id=payments.company_id and c.is_active
));

create policy collector_read_own_wallet on public.collector_wallet_transactions for select to authenticated
using (company_id=private.current_company_id() and collector_id in (
  select c.id from public.collectors c where c.auth_user_id=(select auth.uid())
    and c.company_id=collector_wallet_transactions.company_id and c.is_active
));

-- Approved read-only supervisor monitoring within the current ISP company.
-- No customer reassignment, collector edits, settlements, or settings access.
create policy supervisor_read_company_collectors on public.collectors for select to authenticated
using (
  company_id=private.current_company_id()
  and private.has_company_role(company_id,array['collector_supervisor'])
  and private.has_collector_permission(company_id,'is_super_collector')
);

create policy supervisor_read_company_payments on public.payments for select to authenticated
using (
  company_id=private.current_company_id()
  and private.has_company_role(company_id,array['collector_supervisor'])
  and private.has_collector_permission(company_id,'is_super_collector')
);

create policy supervisor_read_company_wallet on public.collector_wallet_transactions for select to authenticated
using (
  company_id=private.current_company_id()
  and private.has_company_role(company_id,array['collector_supervisor'])
  and private.has_collector_permission(company_id,'is_super_collector')
);

create policy collector_read_own_receipts on public.receipts for select to authenticated
using (company_id=private.current_company_id() and exists (
  select 1 from public.customers c join public.collectors col
    on col.id=c.collector_id and col.company_id=c.company_id
  where c.id=receipts.customer_id and c.company_id=receipts.company_id
    and col.auth_user_id=(select auth.uid()) and col.is_active
));

-- Update legacy collector helpers so SECURITY DEFINER routines cannot escape tenant scope.
create or replace function public.current_fawzinet_collector_id()
returns uuid language sql stable security definer set search_path=''
as $$
  select c.id from public.collectors c
  join private.company_memberships m on m.user_id=c.auth_user_id
    and m.company_id=c.company_id and m.is_active
  where c.auth_user_id=(select auth.uid()) and c.is_active
    and m.role in ('collector','collector_supervisor')
    and c.company_id=private.current_company_id()
  limit 1;
$$;

create or replace function public.collector_can_view_customer(p_customer_id uuid)
returns boolean language sql stable security definer set search_path=''
as $$
  select private.collector_can_access_customer(p_customer_id,private.current_company_id(),private.has_collector_permission(private.current_company_id(),'view_only_due_invoices'));
$$;

create or replace function public.collector_wallet_balance(p_collector_id uuid)
returns numeric language sql stable security definer set search_path=''
as $$
  select coalesce(sum(w.amount),0)
  from public.collector_wallet_transactions w
  where w.collector_id=p_collector_id
    and w.company_id=private.current_company_id()
    and (private.has_company_role(w.company_id,array['company_admin'])
      or p_collector_id=public.current_fawzinet_collector_id()
      or (private.has_company_role(w.company_id,array['collector_supervisor'])
        and private.has_collector_permission(w.company_id,'is_super_collector'))
      or private.has_active_support_session(w.company_id));
$$;

create or replace function public.admin_settle_collector(p_collector_id uuid,p_amount numeric,p_notes text default null)
returns jsonb language plpgsql security definer set search_path=''
as $$
declare v_company uuid; v_balance numeric(12,2);
begin
  select c.company_id into v_company from public.collectors c where c.id=p_collector_id for update;
  if v_company is null or not (
    private.has_company_role(v_company,array['company_admin'])
    or private.has_active_support_session(v_company)
  ) then raise exception 'Not authorized for this ISP company'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Invalid settlement amount'; end if;
  select coalesce(sum(w.amount),0) into v_balance
    from public.collector_wallet_transactions w
    where w.collector_id=p_collector_id and w.company_id=v_company;
  if p_amount>v_balance then raise exception 'Settlement exceeds collector balance'; end if;
  insert into public.collector_wallet_transactions(company_id,collector_id,transaction_type,amount,notes)
  values(v_company,p_collector_id,'settlement',-p_amount,coalesce(p_notes,'Settlement'));
  return jsonb_build_object('collector_id',p_collector_id,'settled',p_amount,'balance',v_balance-p_amount);
end $$;

-- Platform-only company provisioning. Company admins cannot create companies or admins.
create or replace function private.platform_create_company(p_name text,p_slug text,p_initial_admin uuid)
returns uuid language plpgsql security definer set search_path=''
as $$
declare v_company uuid;
begin
  if not private.is_platform_super_admin() then raise exception 'Platform Super Admin only'; end if;
  if p_initial_admin is null or not exists(select 1 from auth.users u where u.id=p_initial_admin and u.email_confirmed_at is not null) then
    raise exception 'A confirmed initial admin account is required';
  end if;
  insert into private.companies(name,slug) values (p_name,lower(p_slug)) returning id into v_company;
  insert into private.company_memberships(company_id,user_id,role,is_active)
    values(v_company,p_initial_admin,'company_admin',true);
  insert into private.company_settings(company_id) values(v_company);
  insert into private.tenant_audit_events(company_id,actor_user_id,action,target_table,target_id,outcome)
    values(v_company,(select auth.uid()),'company.created','private.companies',v_company::text,'success');
  return v_company;
end $$;
revoke all on function private.platform_create_company(text,text,uuid) from public,anon;
grant execute on function private.platform_create_company(text,text,uuid) to authenticated;

-- Do not allow the legacy FawziNet collector provisioning Edge Function or UI
-- to be mistaken for tenant-safe provisioning. The branch version stays fail-closed.
-- New collector identities must be created by a later company-scoped Edge Function.


-- Public RPC boundary for platform company management and per-company settings.
create or replace function public.platform_create_company(
  p_name text,p_slug text,p_initial_admin uuid,p_wish_money_phone text default null
) returns uuid language plpgsql security definer set search_path=''
as $platform_create_company$
declare v_company uuid;
begin
  if not private.is_platform_super_admin() then raise exception 'Platform Super Admin only'; end if;
  v_company := private.platform_create_company(p_name,p_slug,p_initial_admin);
  update private.company_settings
    set wish_money_phone=nullif(regexp_replace(coalesce(p_wish_money_phone,''),'[^0-9]','','g'),''),
        updated_by=(select auth.uid()),updated_at=now()
    where company_id=v_company;
  return v_company;
end $platform_create_company$;
revoke all on function public.platform_create_company(text,text,uuid,text) from public,anon;
grant execute on function public.platform_create_company(text,text,uuid,text) to authenticated;

create or replace function public.platform_list_companies()
returns table(company_id uuid,name text,slug text,status text,created_at timestamptz,wish_money_phone text,whatsapp_sender_phone text)
language plpgsql stable security definer set search_path=''
as $platform_list_companies$
begin
  if not private.is_platform_super_admin() then raise exception 'Platform Super Admin only'; end if;
  return query
    select c.id,c.name,c.slug,c.status,c.created_at,s.wish_money_phone,s.whatsapp_sender_phone
    from private.companies c
    left join private.company_settings s on s.company_id=c.id
    order by c.created_at;
end $platform_list_companies$;
revoke all on function public.platform_list_companies() from public,anon;
grant execute on function public.platform_list_companies() to authenticated;

create or replace function public.get_my_company_settings()
returns table(wish_money_phone text,whatsapp_sender_phone text,whatsapp_provider_instance text,whatsapp_secret_name text,message_templates jsonb)
language plpgsql stable security definer set search_path=''
as $get_my_company_settings$
declare v_company uuid;
begin
  v_company:=private.current_company_id();
  if v_company is null or not private.has_company_role(v_company,array['company_admin']) then
    raise exception 'Company Admin permission required';
  end if;
  return query
    select s.wish_money_phone,s.whatsapp_sender_phone,s.whatsapp_provider_instance,s.whatsapp_secret_name,s.message_templates
    from private.company_settings s where s.company_id=v_company;
end $get_my_company_settings$;
revoke all on function public.get_my_company_settings() from public,anon;
grant execute on function public.get_my_company_settings() to authenticated;

-- Safe company messaging profile for active company members; never exposes provider credentials.
create or replace function public.get_my_company_messaging_profile()
returns table(wish_money_phone text,message_templates jsonb)
language plpgsql stable security definer set search_path=''
as $get_my_company_messaging_profile$
declare v_company uuid;
begin
  v_company:=private.current_company_id();
  if v_company is null or not exists(
    select 1 from private.company_memberships m
    where m.company_id=v_company and m.user_id=(select auth.uid())
      and m.is_active and m.role in ('company_admin','collector','collector_supervisor')
  ) then
    raise exception 'Active company membership required';
  end if;
  return query
    select s.wish_money_phone,s.message_templates
    from private.company_settings s where s.company_id=v_company;
end $get_my_company_messaging_profile$;
revoke all on function public.get_my_company_messaging_profile() from public,anon;
grant execute on function public.get_my_company_messaging_profile() to authenticated;

create or replace function public.update_my_company_settings(
  p_wish_money_phone text,
  p_whatsapp_sender_phone text,
  p_whatsapp_provider_instance text,
  p_whatsapp_secret_name text,
  p_message_templates jsonb
) returns boolean language plpgsql security definer set search_path=''
as $update_my_company_settings$
declare v_company uuid; v_templates jsonb;
begin
  v_company:=private.current_company_id();
  if v_company is null or not private.has_company_role(v_company,array['company_admin']) then
    raise exception 'Company Admin permission required';
  end if;
  v_templates:=coalesce(p_message_templates,'{}'::jsonb);
  if jsonb_typeof(v_templates)<>'object' then raise exception 'Message templates must be a JSON object'; end if;
  if exists(select 1 from jsonb_object_keys(v_templates) as t(key)
    where t.key not in ('reminder_before','reminder_today','reminder_late','payment_confirmation','outage','resolved')) then
    raise exception 'Unsupported message template key';
  end if;
  update private.company_settings
    set wish_money_phone=nullif(regexp_replace(coalesce(p_wish_money_phone,''),'[^0-9]','','g'),''),
        whatsapp_sender_phone=nullif(regexp_replace(coalesce(p_whatsapp_sender_phone,''),'[^0-9]','','g'),''),
        whatsapp_provider_instance=nullif(btrim(p_whatsapp_provider_instance),''),
        whatsapp_secret_name=nullif(btrim(p_whatsapp_secret_name),''),
        message_templates=v_templates,
        updated_by=(select auth.uid()),updated_at=now()
    where company_id=v_company;
  return found;
end $update_my_company_settings$;
revoke all on function public.update_my_company_settings(text,text,text,text,jsonb) from public,anon;
grant execute on function public.update_my_company_settings(text,text,text,text,jsonb) to authenticated;

-- Collector history is retained permanently; deactivation is the only supported removal path.
create or replace function private.prevent_company_collector_hard_delete()
returns trigger language plpgsql set search_path=''
as $prevent_collector_delete$
begin
  raise exception 'Collector accounts must be deactivated, not deleted';
end $prevent_collector_delete$;
revoke all on function private.prevent_company_collector_hard_delete() from public,anon,authenticated;
drop trigger if exists prevent_company_collector_hard_delete on public.collectors;
create trigger prevent_company_collector_hard_delete
  before delete on public.collectors
  for each row execute function private.prevent_company_collector_hard_delete();

-- Secure collector provisioning. Auth user creation is performed by the Edge Function;
-- this RPC binds that identity to the caller's server-derived company.
create or replace function public.create_company_collector(
  p_actor_user_id uuid,
  p_new_user_id uuid,
  p_name text,
  p_phone text,
  p_login_email text,
  p_role text default 'collector',
  p_permissions jsonb default null
) returns uuid
language plpgsql security definer set search_path=''
as $create_company_collector$
declare
  v_company uuid;
  v_collector_id uuid;
  v_permissions jsonb;
  v_auth_email text;
begin
  select m.company_id into v_company
  from private.company_memberships m
  where m.user_id=p_actor_user_id and m.is_active and m.role='company_admin';
  if v_company is null then
    raise exception 'Company Admin permission required to create collectors';
  end if;
  if p_new_user_id is null then raise exception 'New Auth user ID is required'; end if;
  if p_role is null or p_role not in ('collector','collector_supervisor') then
    raise exception 'Only Collector or Collector Supervisor accounts may be created';
  end if;
  if p_name is null or length(btrim(p_name)) not between 2 and 120 then
    raise exception 'Collector name must contain 2 to 120 characters';
  end if;
  if p_login_email is null or position('@' in p_login_email)=0 then
    raise exception 'A valid collector login email is required';
  end if;
  select lower(u.email) into v_auth_email from auth.users u
    where u.id=p_new_user_id and u.email_confirmed_at is not null;
  if v_auth_email is null or v_auth_email<>lower(btrim(p_login_email)) then
    raise exception 'Collector Auth identity does not match the confirmed login email';
  end if;
  v_permissions := coalesce(p_permissions,
    '{"view_only_due_invoices":false,"view_dashboard_values":false,"can_create_invoice":false,"allow_partial_collect":false,"can_create_invoice_with_auto_renew":false,"can_view_transactions_mobile":false,"is_super_collector":false}'::jsonb);
  if jsonb_typeof(v_permissions) <> 'object'
     or not (v_permissions ?& array[
       'view_only_due_invoices','view_dashboard_values','can_create_invoice',
       'allow_partial_collect','can_create_invoice_with_auto_renew',
       'can_view_transactions_mobile','is_super_collector'
     ])
     or v_permissions - array[
       'view_only_due_invoices','view_dashboard_values','can_create_invoice',
       'allow_partial_collect','can_create_invoice_with_auto_renew',
       'can_view_transactions_mobile','is_super_collector'
     ] <> '{}'::jsonb
     or jsonb_typeof(v_permissions->'view_only_due_invoices') <> 'boolean'
     or jsonb_typeof(v_permissions->'view_dashboard_values') <> 'boolean'
     or jsonb_typeof(v_permissions->'can_create_invoice') <> 'boolean'
     or jsonb_typeof(v_permissions->'allow_partial_collect') <> 'boolean'
     or jsonb_typeof(v_permissions->'can_create_invoice_with_auto_renew') <> 'boolean'
     or jsonb_typeof(v_permissions->'can_view_transactions_mobile') <> 'boolean'
     or jsonb_typeof(v_permissions->'is_super_collector') <> 'boolean' then
    raise exception 'Collector permissions must contain exactly the seven approved boolean switches';
  end if;
  insert into private.company_memberships(company_id,user_id,role,is_active,permissions)
    values(v_company,p_new_user_id,p_role,true,v_permissions);
  insert into public.collectors(company_id,name,phone,is_active,auth_user_id,login_email)
    values(v_company,btrim(p_name),nullif(btrim(p_phone),''),true,p_new_user_id,lower(btrim(p_login_email)))
    returning id into v_collector_id;
  insert into private.tenant_audit_events(company_id,actor_user_id,action,target_table,target_id,outcome)
    values(v_company,p_actor_user_id,'collector.created','public.collectors',v_collector_id::text,'success');
  return v_collector_id;
end $create_company_collector$;
revoke all on function public.create_company_collector(uuid,uuid,text,text,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.create_company_collector(uuid,uuid,text,text,text,text,jsonb) to service_role;

-- Company Admin-only collector listing and management. These RPCs expose no other tenant.
create or replace function public.company_admin_list_collectors()
returns table(
  id uuid,name text,phone text,is_active boolean,created_at timestamptz,
  auth_user_id uuid,login_email text,role text,permissions jsonb
)
language plpgsql stable security definer set search_path=''
as $list_company_collectors$
declare v_company uuid;
begin
  select m.company_id into v_company from private.company_memberships m
    where m.user_id=(select auth.uid()) and m.is_active and m.role='company_admin';
  if v_company is null then raise exception 'Company Admin permission required'; end if;
  return query
    select c.id,c.name,c.phone,c.is_active,c.created_at,c.auth_user_id,c.login_email,
      m.role,m.permissions
    from public.collectors c
    join private.company_memberships m on m.user_id=c.auth_user_id and m.company_id=c.company_id
    where c.company_id=v_company
    order by c.created_at desc;
end $list_company_collectors$;
revoke all on function public.company_admin_list_collectors() from public,anon;
grant execute on function public.company_admin_list_collectors() to authenticated;

create or replace function public.company_admin_update_collector(
  p_collector_id uuid,p_name text,p_phone text,p_role text,p_is_active boolean,p_permissions jsonb
) returns boolean
language plpgsql security definer set search_path=''
as $update_company_collector$
declare v_company uuid; v_user uuid;
begin
  select m.company_id,m.user_id into v_company,v_user
  from private.company_memberships m
  join public.collectors c on c.auth_user_id=m.user_id and c.company_id=m.company_id
  where c.id=p_collector_id and m.role in ('collector','collector_supervisor')
  limit 1;
  if v_company is null or not private.has_company_role(v_company,array['company_admin'])
     or v_company<>private.current_company_id() then
    raise exception 'Only this company admin may manage its collectors';
  end if;
  if p_role not in ('collector','collector_supervisor') then
    raise exception 'Only Collector or Collector Supervisor roles are permitted';
  end if;
  if p_name is null or length(btrim(p_name)) not between 2 and 120 then
    raise exception 'Collector name must contain 2 to 120 characters';
  end if;
  if p_is_active is null then raise exception 'Collector active state is required'; end if;
  if p_permissions is null or jsonb_typeof(p_permissions)<>'object'
     or not (p_permissions ?& array[
       'view_only_due_invoices','view_dashboard_values','can_create_invoice',
       'allow_partial_collect','can_create_invoice_with_auto_renew',
       'can_view_transactions_mobile','is_super_collector'
     ])
     or p_permissions - array[
       'view_only_due_invoices','view_dashboard_values','can_create_invoice',
       'allow_partial_collect','can_create_invoice_with_auto_renew',
       'can_view_transactions_mobile','is_super_collector'
     ] <> '{}'::jsonb
     or jsonb_typeof(p_permissions->'view_only_due_invoices')<>'boolean'
     or jsonb_typeof(p_permissions->'view_dashboard_values')<>'boolean'
     or jsonb_typeof(p_permissions->'can_create_invoice')<>'boolean'
     or jsonb_typeof(p_permissions->'allow_partial_collect')<>'boolean'
     or jsonb_typeof(p_permissions->'can_create_invoice_with_auto_renew')<>'boolean'
     or jsonb_typeof(p_permissions->'can_view_transactions_mobile')<>'boolean'
     or jsonb_typeof(p_permissions->'is_super_collector')<>'boolean' then
    raise exception 'Exactly the seven approved boolean permissions are required';
  end if;

  update private.company_memberships
    set role=p_role,is_active=p_is_active,permissions=p_permissions,updated_at=now()
    where company_id=v_company and user_id=v_user;
  update public.collectors
    set name=btrim(p_name),phone=nullif(btrim(p_phone),''),is_active=p_is_active
    where id=p_collector_id and company_id=v_company;
  insert into private.tenant_audit_events(company_id,actor_user_id,action,target_table,target_id,outcome)
    values(v_company,(select auth.uid()),
      case when not p_is_active then 'collector.deactivated' else 'collector.updated' end,
      'public.collectors',p_collector_id::text,'success');
  return true;
end $update_company_collector$;
revoke all on function public.company_admin_update_collector(uuid,text,text,text,boolean,jsonb) from public,anon;
grant execute on function public.company_admin_update_collector(uuid,text,text,text,boolean,jsonb) to authenticated;

-- Platform support is explicit, scoped to one company, reason-recorded and time-limited.
create or replace function private.platform_start_support_session(p_company_id uuid,p_reason text)
returns uuid language plpgsql security definer set search_path=''
as $support_start$
declare v_session uuid;
begin
  if not private.is_platform_super_admin() then raise exception 'Platform Super Admin only'; end if;
  if p_reason is null or length(btrim(p_reason))<10 then raise exception 'A support reason of at least 10 characters is required'; end if;
  if not exists(select 1 from private.companies c where c.id=p_company_id and c.status='active') then
    raise exception 'Company not found or inactive';
  end if;
  insert into private.platform_support_sessions(platform_user_id,company_id,reason,expires_at)
    values((select auth.uid()),p_company_id,btrim(p_reason),now()+interval '1 hour')
    returning id into v_session;
  insert into private.tenant_audit_events(company_id,actor_user_id,support_session_id,action,target_table,target_id,outcome,reason)
    values(p_company_id,(select auth.uid()),v_session,'support.session_started','private.platform_support_sessions',v_session::text,'success',btrim(p_reason));
  return v_session;
end $support_start$;
revoke all on function private.platform_start_support_session(uuid,text) from public,anon;
grant execute on function private.platform_start_support_session(uuid,text) to authenticated;

create or replace function private.platform_end_support_session(p_session_id uuid)
returns boolean language plpgsql security definer set search_path=''
as $support_end$
declare v_company uuid;
begin
  if not private.is_platform_super_admin() then raise exception 'Platform Super Admin only'; end if;
  update private.platform_support_sessions
    set ended_at=now()
    where id=p_session_id and platform_user_id=(select auth.uid()) and ended_at is null
    returning company_id into v_company;
  if v_company is null then return false; end if;
  insert into private.tenant_audit_events(company_id,actor_user_id,support_session_id,action,target_table,target_id,outcome)
    values(v_company,(select auth.uid()),p_session_id,'support.session_ended','private.platform_support_sessions',p_session_id::text,'success');
  return true;
end $support_end$;
revoke all on function private.platform_end_support_session(uuid) from public,anon;
grant execute on function private.platform_end_support_session(uuid) to authenticated;

-- Collector payment RPC remains atomic and tenant-scoped; partial collection is
-- denied unless the explicit company membership capability is enabled.
create or replace function public.collector_record_payment(
  p_invoice_id uuid,p_amount numeric,p_method text default 'قبض بالمكتب',p_notes text default null
) returns jsonb language plpgsql security definer set search_path=''
as $collector_payment$
declare
  v_company uuid;
  v_collector uuid;
  v_invoice public.invoices%rowtype;
  v_payment public.payments%rowtype;
  v_remaining numeric(12,2);
begin
  v_company := private.current_company_id();
  v_collector := public.current_fawzinet_collector_id();
  if v_company is null or v_collector is null then raise exception 'Active company collector membership required'; end if;
  if p_amount is null or p_amount<=0 then raise exception 'Payment amount must be greater than zero'; end if;

  select i.* into v_invoice
  from public.invoices i
  join public.customers c on c.id=i.customer_id and c.company_id=i.company_id
  where i.id=p_invoice_id and i.company_id=v_company and c.collector_id=v_collector
  for update of i;
  if not found then raise exception 'Invoice is not assigned to this collector'; end if;

  v_remaining := greatest(0,coalesce(v_invoice.total,0)-coalesce(v_invoice.amount_paid,0));
  if p_amount>v_remaining then raise exception 'Payment exceeds remaining balance'; end if;
  if p_amount<v_remaining and not private.has_collector_permission(v_company,'allow_partial_collect') then
    raise exception 'Partial collection is disabled for this collector';
  end if;

  insert into public.payments(company_id,invoice_id,amount,receipt_number,payment_date,method,notes,collector_id)
  values(v_company,p_invoice_id,p_amount,'REC-'||right(replace(gen_random_uuid()::text,'-',''),8),now(),
    coalesce(nullif(p_method,''),'قبض بالمكتب'),p_notes,v_collector)
  returning * into v_payment;

  -- Existing payment trigger recalculates invoice amount_paid/status.
  insert into public.collector_wallet_transactions(company_id,collector_id,transaction_type,amount,payment_id,notes)
  values(v_company,v_collector,'collection',p_amount,v_payment.id,'Collection from subscriber');

  return jsonb_build_object('payment_id',v_payment.id,'receipt_number',v_payment.receipt_number,
    'amount',p_amount,'remaining',greatest(0,v_remaining-p_amount));
end $collector_payment$;


commit;

\set ON_ERROR_STOP on

-- Explicitly authorize these review scripts only inside this disposable CI database.
select set_config('app.allow_disposable_tenant_cutover','true',false);

-- Run Phase 1 foundation and the company isolation cutover against this disposable DB.
\i supabase/review/company_tenancy_phase1.sql
\i supabase/review/company_tenancy_cutover.sql

-- Capture stable IDs before switching to authenticated callers.
select id as fawzinet_company_id from private.companies where slug='fawzinet' \gset
select id as fawzinet_customer_id from public.customers where name='FawziNet Customer' \gset
select set_config('test.fawzinet_company_id', :'fawzinet_company_id', false);
select set_config('test.fawzinet_customer_id', :'fawzinet_customer_id', false);

-- Owner can see only the original FawziNet customer before opening support.
select set_config('request.jwt.claim.sub','f4de7792-3589-4882-a033-3791fd4d7a9d',false);
set role authenticated;
do $$
begin
  if (select count(*) from public.customers) <> 1 then
    raise exception 'FawziNet owner must initially see exactly one FawziNet customer';
  end if;
end $$;

-- Only the platform owner can create another ISP and appoint its first admin.
select public.platform_create_company('Second ISP','second-isp','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa','78999999') as second_company_id \gset
select set_config('test.second_company_id', :'second_company_id', false);

-- Second company admin sees only its own company, and inserts inherit its tenant.
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $$
begin
  if (select count(*) from public.customers) <> 0 then
    raise exception 'Second ISP admin can see FawziNet data';
  end if;
  if (select count(*) from public.services) <> 0 then
    raise exception 'Second ISP admin can see FawziNet services';
  end if;
end $$;
insert into public.customers(name) values ('Second ISP Customer');
-- Company Admin may update only the settings for the company derived from their login.
select public.update_my_company_settings(
  '78999999','96170123456','second-isp-instance','second-isp-hypersender',
  '{"outage":"Network outage notice","resolved":"Service restored"}'::jsonb
);
do $company_settings_test$
begin
  if not exists(
    select 1 from public.get_my_company_settings()
    where wish_money_phone='78999999'
      and whatsapp_sender_phone='96170123456'
      and whatsapp_provider_instance='second-isp-instance'
      and whatsapp_secret_name='second-isp-hypersender'
  ) then raise exception 'Company-specific settings were not saved correctly'; end if;
end $company_settings_test$;


do $$
begin
  if (select count(*) from public.customers) <> 1 then
    raise exception 'Second ISP admin cannot see its own customer';
  end if;
  begin
    insert into public.customers(company_id, name)
    values (current_setting('test.fawzinet_company_id')::uuid,'Forged cross-company row');
    raise exception 'Cross-company insert unexpectedly succeeded';
  exception when raise_exception then
    if sqlerrm = 'Cross-company insert unexpectedly succeeded' then raise; end if;
  end;
end $$;

-- A company admin cannot create another ISP or appoint an Admin.
do $$
begin
  begin
    perform private.platform_create_company('Forbidden ISP','forbidden-isp','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa');
    raise exception 'Company admin unexpectedly created an ISP';
  exception when raise_exception then
    if sqlerrm = 'Company admin unexpectedly created an ISP' then raise; end if;
  end;
end $$;

-- A cross-company parent reference must fail even when the referenced UUID exists.
do $$
begin
  begin
    insert into public.invoices(invoice_number,customer_id,subtotal)
    values ('SECOND-CROSS-REF', current_setting('test.fawzinet_customer_id')::uuid,30);
    raise exception 'Cross-company invoice/customer reference unexpectedly succeeded';
  exception when foreign_key_violation then
    null;
  end;
end $$;

-- A company admin cannot invoke the privileged provisioning RPC or escalate roles.
set role authenticated;
select set_config('request.jwt.claim.sub','aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',false);
do $role_escalation_test$
begin
  begin
    perform public.create_company_collector(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'f4de7792-3589-4882-a033-3791fd4d7a9d',
      'Forbidden Admin','+96170111111','fkawekji@gmail.com','company_admin',null
    );
    raise exception 'Company admin unexpectedly invoked privileged collector provisioning';
  exception when insufficient_privilege then
    null;
  end;
end $role_escalation_test$;

-- Even the privileged server boundary rejects company-admin role escalation and client-supplied permissions.
reset role;
set role service_role;
do $provisioning_role_guard$
begin
  begin
    perform public.create_company_collector(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'f4de7792-3589-4882-a033-3791fd4d7a9d',
      'Forbidden Admin','+96170111111','fkawekji@gmail.com','company_admin',null
    );
    raise exception 'Collector provisioning unexpectedly accepted company_admin role';
  exception when raise_exception then
    if sqlerrm='Collector provisioning unexpectedly accepted company_admin role' then raise; end if;
  end;
  begin
    perform public.create_company_collector(
      'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
      'f4de7792-3589-4882-a033-3791fd4d7a9d',
      'Forged Permissions','+96170111111','fkawekji@gmail.com','collector',
      '{"allow_partial_collect":true}'::jsonb
    );
    raise exception 'Collector provisioning unexpectedly accepted client-supplied permissions';
  exception when raise_exception then
    if sqlerrm='Collector provisioning unexpectedly accepted client-supplied permissions' then raise; end if;
  end;
end $provisioning_role_guard$;

-- The Edge Function calls this RPC with service_role after validating the bearer-token user.
reset role;
set role service_role;
select public.create_company_collector(
  'aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa',
  'bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',
  'Second ISP Collector','+96170123456','second-collector@example.test','collector',null
);
insert into public.customers(company_id,name,collector_id)
values (:'second_company_id'::uuid,'Assigned Second ISP Customer',
  (select id from public.collectors where auth_user_id='bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb'));
insert into public.invoices(company_id,invoice_number,customer_id,subtotal)
values (:'second_company_id'::uuid,'SECOND-ISP-001',
  (select id from public.customers where name='Assigned Second ISP Customer'),30);
set role authenticated;
select set_config('request.jwt.claim.sub','bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb',false);
do $collector_profile_test$
begin
  if not exists(select 1 from public.get_my_company_messaging_profile()
    where wish_money_phone='78999999') then
    raise exception 'Collector cannot access safe messaging profile for own company';
  end if;
end $collector_profile_test$;
do $collector_test$
begin
  if (select count(*) from public.customers) <> 1 then
    raise exception 'Collector must see only their assigned customer';
  end if;
  if (select count(*) from public.invoices) <> 1 then
    raise exception 'Collector must see only their assigned unpaid invoice';
  end if;
  if (select count(*) from public.services) <> 0 then
    raise exception 'Collector must not see another ISP services';
  end if;
  if (select count(*) from public.customers where name='FawziNet Customer') <> 0 then
    raise exception 'Collector can see FawziNet customer data';
  end if;
end $collector_test$;
update public.customers set notes='unauthorized edit' where name='Assigned Second ISP Customer';
do $collector_update_test$
begin
  if exists(select 1 from public.customers where notes='unauthorized edit') then
    raise exception 'Collector unexpectedly updated customer data';
  end if;
end $collector_update_test$;

-- Platform owner must explicitly open a reason-recorded support session to inspect another ISP.
select set_config('request.jwt.claim.sub','f4de7792-3589-4882-a033-3791fd4d7a9d',false);
select private.platform_start_support_session(:'second_company_id'::uuid,'Automated isolation smoke test support session');
do $$
begin
  if not private.is_platform_super_admin() then raise exception 'Platform owner identity was lost after support start'; end if;
  if not private.has_active_support_session(current_setting('test.second_company_id')::uuid) then raise exception 'Support session was not active for second ISP'; end if;
  if (select count(*) from public.customers) <> 3 then
    raise exception 'Platform support session expected 3 customers, got %; active_support=%; platform_admin=%', (select count(*) from public.customers), private.has_active_support_session(current_setting('test.second_company_id')::uuid), private.is_platform_super_admin();
  end if;
end $$;

reset role;
select 'tenant isolation smoke tests passed' as result;

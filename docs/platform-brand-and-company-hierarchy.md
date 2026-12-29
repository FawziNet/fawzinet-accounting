# FawziNet Solution — platform and ISP hierarchy

## Product hierarchy

- **FawziNet Solution** is the parent platform and product identity.
- ISP companies are independent tenants beneath the platform. Initial examples:
  - IssaNet
  - OnaidaNet
  - TiziNet
- The examples are illustrative company names, not seeded production records.

## Authority boundaries

- The Platform Super Admin is the platform owner. Only this role may create ISP companies and assign each company's initial Company Admin.
- Each Company Admin administers only their own ISP company and may manage that company's collectors.
- A Company Admin cannot create another ISP, create or promote another Company Admin, grant platform roles, or access another ISP.
- Collectors and optional Collector Supervisors remain scoped to their own ISP company.

## Tenant-owned settings and records

Each ISP company owns and isolates its customers, services, invoices, payments, receipts, expenses, collectors, collection assignments, Wish Money phone, WhatsApp sender/provider settings, and message templates.

No company may read or write another company's records. Tenant ownership and role checks must be enforced by database policies and trusted server-side functions, not by browser filters.

## Rollout safety

This document records the approved product hierarchy only. It does not create companies, users, or database records; does not alter Supabase; and does not authorize a production deployment. Existing FawziNet data remains untouched until a safe tenant migration and authorization implementation is available.

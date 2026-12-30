# LB Invoices 🇱🇧

Independent invoice and collection application scaffold, isolated in the `lb-invoices/` folder and the `lb-invoices-build` branch.

## Included
- Lebanese flag-inspired LB Invoices identity and static, animation-free responsive interface.
- Dashboard counts: overdue customers, pending customers, and partially paid customers.
- Customer records with name/phone search.
- Invoice creation, payment collection, remaining-balance tracking, and partial-payment list.
- Search by subscriber name or phone in every list, including dashboard balances, invoices, customers, and receipts.
- Searchable payment receipt history with a print-ready receipt.
- After a payment is recorded, the app automatically asks the existing Supabase Edge Function `send-whatsapp` used by FawziNet to send a payment-confirmation receipt. No reminder or campaign messaging is included. A successful function response means accepted by the sender, not confirmed delivered.

## Backend setup
1. Apply `supabase/lb-invoices-schema.sql` to the intended Supabase project.
2. The current scaffold points to the existing FawziNet Supabase project and reuses its `send-whatsapp` Edge Function. It creates only `lb_*` tables; it does not alter FawziNet tables or customer data.
3. Sign in with an existing authorized Supabase Auth account. RLS scopes all LB rows to the signed-in user.
4. Deploy this folder as a separate Vercel project with Root Directory set to `lb-invoices`.

## Important
This is the first implementation scaffold, not a production-certified release. Verify authentication, WhatsApp receipt sending, and payment flows in a safe test account before real use. The database also enforces that each payment belongs to the same customer as its invoice.
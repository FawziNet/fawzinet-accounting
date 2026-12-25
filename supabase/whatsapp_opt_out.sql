-- Allow customers to opt out of WhatsApp messages.
ALTER TABLE public.customers
ADD COLUMN IF NOT EXISTS whatsapp_opt_out boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.customers.whatsapp_opt_out IS
'When true, exclude this customer from all WhatsApp broadcast recipient lists.';

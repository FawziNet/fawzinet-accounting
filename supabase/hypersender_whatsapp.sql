-- Hypersender integration: distinguish accepted/queued requests from delivered messages.
ALTER TABLE public.whatsapp_broadcast_logs
  DROP CONSTRAINT IF EXISTS whatsapp_broadcast_logs_status_check;

ALTER TABLE public.whatsapp_broadcast_logs
  ADD CONSTRAINT whatsapp_broadcast_logs_status_check
  CHECK (status IN ('queued', 'sent', 'failed'));

COMMENT ON COLUMN public.whatsapp_broadcast_logs.meta_message_id IS
  'Legacy column: stores the Hypersender queued_request_uuid or provider message ID.';

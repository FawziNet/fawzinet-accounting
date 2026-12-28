# WhatsApp delivery-status audit — 2026-12-28

**Scope:** Read-only review of the live `send-whatsapp` Edge Function deployment, feature-branch source, message-log rows, and Hypersender V2 documentation.  
**Production impact:** None. No messages were sent, no webhook was registered, no secrets were read, and no database or function was changed.

## Verified live state

- Supabase `send-whatsapp` is ACTIVE at version 13 with JWT verification enabled.
- The deployed function uses a fixed Hypersender instance ID and server-side `HYPERSENDER_API_KEY`.
- The function sends through Hypersender V2 `send-text-safe`.
- Hypersender V2 immediately acknowledges accepted requests with `queued_request_uuid`; that response is not proof of delivery.
- The app's current `sendWhatsAppMessage` code writes a log row with status `queued`, stores `data.queued_request_uuid || data.message_id` in the legacy `meta_message_id` field (prioritizing the queue reference needed for status lookup), and leaves `sent_at` null while the request is queued.
- Current `whatsapp_broadcast_logs` contains 156 rows: 151 `queued`, 5 `sent`, and 0 `failed`. These values do not establish how many customers actually received messages.
- Recent Supabase Edge gateway logs show successful HTTP POST responses from the Edge Function, but the gateway log does not expose the provider's final queue result or delivery receipt.
- The branch and deployed function still use a single fixed FawziNet instance. This must not be reused for other ISP companies.

## Root cause in the status model

The current app treats the initial Hypersender queue acknowledgement as an accepted request and stores it as `queued`, but there is no implemented follow-up that reliably changes that row after the queued request is processed or after WhatsApp emits a delivery acknowledgement. The `sent_at` timestamp is also populated too early.

Therefore, a green/success response from the Edge Function means only that Hypersender accepted the request for processing. It must not be presented as “delivered” or “sent to customer”.

## Official provider contract

- Hypersender's Get Queued Request endpoint is `GET /api/whatsapp/v2/{instance}/queued-requests/{queued_request_uuid}`.
- Its response includes `response_status` and `response_body`; a null status means processing is still underway, and a non-success response includes provider error details.
- Hypersender recommends webhooks for real-time sent/delivered/read/failure updates; WhatsApp webhooks include `message.ack`.
- Request references are retained for 30 days. Status polling is rate-limited; avoid uncontrolled polling and never resend an uncertain request without checking its first result.

References:
- https://docs.hypersender.com/v2/api-reference/whatsapp/queued-requests/get-queued-request
- https://docs.hypersender.com/v2/api-reference/whatsapp/queued-requests
- https://docs.hypersender.com/v2/api-reference/whatsapp/webhooks/create-webhook

## Required implementation — not yet applied

1. Separate provider queue ID from WhatsApp message ID in the log model; do not overload `meta_message_id`.
2. Keep initial state as `queued` / “قيد المعالجة”; set `sent_at` only after the provider's processed result confirms a successful send.
3. Add a server-only status lookup path using the stored queue UUID and provider credentials; rate-limit and batch it safely.
4. Prefer a secured Hypersender `message.ack` webhook for delivered/read updates, with a long random authorization secret and idempotent event processing.
5. Map provider response failures into `failed` with the exact provider error, and retain the provider status code for diagnosis.
6. Do not automatically retry a request whose outcome is uncertain; first query its queue status to avoid duplicate messages.
7. Preserve the existing product decision: no WhatsApp Broadcast page. This work is for payment confirmations, reminders, and their delivery status only.
8. For ISPInvoices, store provider instance credentials and sender settings per company; resolve the sender from the authenticated company's trusted server-side settings. Keep Wish Money destination separate from the WhatsApp sender.

## Test gates

- One administrator-only test message to the configured FawziNet test recipient, after explicit approval and after verifying the instance connection.
- Verify queue acknowledgement, final queue response, provider error handling, and a real `message.ack` callback.
- Verify duplicate webhook deliveries do not create duplicate status transitions.
- Verify no collector can choose another sender or another company's instance.
- Verify office collection remains print-first with WhatsApp as a separate optional action; Wish Money and payment confirmation flows continue to use the company-configured sender.

**No live configuration change is authorized by this audit.**


## Branch-only correction after the audit

The feature branch now prioritizes `queued_request_uuid` over `message_id` when storing the provider reference in the existing `meta_message_id` field, because the queue UUID is required by the provider's queued-request status endpoint. It also keeps `sent_at` null while status is `queued`. The existing column name remains legacy/misleading; a future reviewed migration should add a dedicated `provider_queue_uuid` field and separate WhatsApp message ID, then backfill only where provider data permits. No production schema change has been made.


## Additional branch UI findings — reminder lifecycle

A follow-up source review found two user-interface behaviors that must be corrected together with the provider status implementation:

- `sendCustomerReminder` removes the customer's reminder row immediately after Hypersender accepts the queue request. The row is not removed because delivery succeeded; it is hidden while the message is still only `queued`.
- `startBulkReminders` counts provider queue acknowledgements as “accepted” and reports failures separately. It does include a final warning that acceptance is not delivery, but the displayed progress must remain explicitly labelled as queue acceptance, not successful delivery.
- The `source` argument passed to `sendWhatsAppMessage` (reminder, receipt, etc.) is currently unused and is not persisted in the log. This prevents reliable filtering/auditing of message purpose.
- Because there is no status webhook or polling yet, simply keeping the reminder row visible would allow a user to resend an unresolved request; simply hiding it makes pending work disappear. The durable fix must add an idempotent per-request status lifecycle and a safe “check existing request before retry” rule. Do not patch this by adding a client-only timeout or blind resend.

**Required UX acceptance:** queued reminders remain visible with a clear “قيد المعالجة — لم يتم تأكيد الوصول” state; retry is unavailable until the server checks the original queue UUID and determines that retry is safe. Bulk progress must say “طلبات قُبلت في قائمة الانتظار” and separately report confirmed sent/delivered/failed counts only when provider evidence exists.


# LB Invoices 🇱🇧

Standalone Android collection app. The interface is bundled locally in the Android APK; it is not a browser shortcut or a separate customer database.

## Data flow
- Reads assigned customers and their open FawziNet invoices through the existing collector-scoped RLS policies.
- Reads active FawziNet services and assigned customer-service links through the authenticated `lb-invoices-data` Edge Function. That endpoint validates the signed-in user and active collector mapping before returning service data and links for that collector's assigned customers.
- Records each collection through the existing atomic `collector_record_payment` database function. This writes to FawziNet's original `payments` table and collector wallet ledger; invoice balances/status are recalculated by the existing payment trigger.
- Sends payment confirmation through the existing FawziNet `send-whatsapp` Edge Function and Hypersender server route. Collectors can send only a receipt for their own recorded payment.
- No reminders, broadcasts, independent LB customer/invoice/payment writes, or service editing are included.

## Android
- Application ID: `com.fawzinet.lbinvoices`
- Build: `cd lb-invoices/android && gradle assembleDebug`
- GitHub Actions builds and uploads the debug APK artifact when Android assets change on `lb-invoices-build`.

## Account requirement
The collector must have an active Supabase Auth login linked to `collectors.auth_user_id`. The app does not create or link collector accounts. If no active collector login is linked, the data endpoint rejects the session rather than showing another company's data.

## Production safety
No production tables, RLS policies, customer records, invoice records, or existing payment records are modified by the app setup itself. Actual collection writes occur only after a collector submits a positive amount for one of their assigned invoices.

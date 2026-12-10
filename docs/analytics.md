# Analytics

Every event lives in `SipTrack/Core/Telemetry.swift`. Add new ones there.

| Event | Parameters | When |
|---|---|---|
| `night_started` | | a night is created |
| `drink_logged` | | a drink is added |
| `photo_upload_started` / `_ok` | | each upload attempt |
| `photo_upload_failed` | `step`, `code` | an attempt fails |
| `sms_code_requested` / `_sent`, `sms_verified` | | phone verification |
| `sms_failed` | `step`, `code` | sending or verifying fails |
| `friend_request_sent` / `_accepted` | | |
| `report_requested` | `kind` | an AI report is asked for |
| `backend_call_failed` | `function`, `code`, `status` | any callable fails |

**Never send:** BAC, drink type or quantity, phone, name, username, user text or
full error messages.

## Owner steps, before the release
1. Firebase console: enable Google Analytics for the project. If it issues a new
   `GoogleService-Info.plist`, replace the one in the repo.
2. Register custom dimensions `step`, `code`, `function`, `kind`.
3. Build two funnels: `sms_code_requested` → `sms_code_sent` → `sms_verified`, and
   `photo_upload_started` → `photo_upload_ok`.
4. Update the App Store privacy labels: product interaction, user ID and device ID
   are now also used for analytics.
5. Update `tracksip.online/policy`.

## Check on a device
Run with `-FIRDebugEnabled` and watch DebugView. Force one SMS failure and one
offline photo upload, and confirm no forbidden data appears.

# Monitoring

Everything the app reports about itself goes through one service,
`SipTrack/Services/Monitoring.swift`, built once in `AppContainer`. Tests use
`RecordingMonitoring` (`siptrackTests/MonitoringFakes.swift`).

| Call | Goes to |
|---|---|
| `error(_:where:)` | Crashlytics, as a non-fatal: the error's domain and code, `where`, and the callable's code when the backend gave one. Never its message. |
| `event(_:)` | Firebase Analytics, only while `MonitoringSwitch.analytics` is on. |
| `step(_:)` | A Crashlytics breadcrumb (kept with the next crash or non-fatal) and the phone's log (`online.tracksip`, category `monitoring`). Replaces `PostTrace`. |
| `set(_:)` | A Crashlytics key. |
| `setUser(_:)` | The uid on Crashlytics, and on Analytics while it is on. |

Another backend (Sentry, say) is one new type that conforms to `Monitoring`, built on
its line in `AppContainer`.

## Events

| Event | Parameters | When |
|---|---|---|
| `night_started` | | a night is created |
| `drink_logged` | | a drink is added |
| `photo_upload_started` | | each upload attempt |
| `photo_upload_ok` | | a post is confirmed (by the call, or found stored) |
| `photo_upload_failed` | `step` (`call`, `read`), `code` | an attempt fails; not for an account without a username |
| `sms_code_requested`, `sms_code_sent`, `sms_verified` | | phone verification |
| `sms_failed` | `step` (`send`, `verify`), `code` | sending or verifying fails |
| `friend_request_sent`, `friend_request_accepted` | | |
| `report_requested` | `kind` | an AI report is asked for |
| `backend_call_failed` | `function`, `code`, `status` | any backend call fails |

The only parameter keys ever sent are `step`, `code`, `function`, `status` and `kind`
(`MonitoringPrivacy.allowedParameterKeys`); anything else is dropped before it leaves the
phone, and `MonitoringTests` fails if an event carries a key outside that list or one
naming BAC, drinks, amounts, a phone, a name, an email or someone's text.

## Non-fatals

| `where` | What |
|---|---|
| `backend.<function>` | every failed backend call, from the one call point (`FirebaseManager.callFunction`) |
| `sms.send`, `sms.verify` | phone verification |
| `photo.upload` | a photo post the queue gives up on (rejected, or out of retries) |
| `auth.unclassified` | a sign-in error with no message of its own |

Not reported: the camera's warm-up call, a call the app cancelled, and a call made while
the phone is offline.

## Crashlytics keys

| Key | Values |
|---|---|
| `tab` | `nights`, `social`, `search`, `settings` |
| `night_active` | `yes`, `no` |
| `app_version` | `AppVersion.current`, e.g. `Version 1.0.31 (202612181200)` |

**Never sent anywhere:** BAC, drink type or quantity, amounts, phone, name, username,
someone's own text, or a full error message.

## Turning Analytics on

It ships off: `FirebaseAnalyticsCollectionEnabled` is false in `Info.plist`, and the
monitor drops every event while `MonitoringSwitch.analytics` is false. Turn it on only
after the owner has:

1. Enabled Google Analytics for the Firebase project. If it issues a new
   `GoogleService-Info.plist`, replace the one in the repo.
2. Updated the App Store privacy labels: product interaction, user ID and device ID are
   then also used for analytics. Add the analytics purpose to those three entries of
   `PrivacyInfo.xcprivacy` in the same pull request.
3. Updated `tracksip.online/policy`.

Then set `MonitoringSwitch.analytics = true`: at launch the monitor turns collection on,
which overrides the Info.plist key. In the console, register the custom dimensions
`step`, `code`, `function` and `kind`, and build two funnels:
`sms_code_requested` → `sms_code_sent` → `sms_verified`, and
`photo_upload_started` → `photo_upload_ok`.

## Check on a device

Run with `-FIRDebugEnabled` and watch DebugView (with the switch on) and Crashlytics.
Force one SMS failure and one photo upload that fails, and confirm no forbidden data
appears.

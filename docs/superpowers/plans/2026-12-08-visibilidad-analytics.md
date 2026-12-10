# Visibilidad con Firebase Analytics Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** See daily users, what they do, and when SMS, uploads or backend calls fail.

**Architecture:** One `Telemetry` file owns every event as a Swift enum and is the only place that imports `FirebaseAnalytics`. Events are logged at the few existing chokepoints, not in views.

**Tech Stack:** Swift, firebase-ios-sdk (already a package, from 12.13.0), Swift Testing / XCTest as the existing `siptrackTests` use.

**Spec:** `docs/superpowers/specs/2026-12-08-visibilidad-analytics-design.md`

## Global Constraints
- Branch from `origin/dev`. The checkout at hand is stale.
- No advertising identifier (IDFA).
- Never in an event: BAC, drink type or quantity, phone, name, username, user text, full error messages.
- Event and parameter names exactly as in Task 1.
- `SipTrack/`, `Firebase/` and `siptrackTests/` files are listed by hand: register new files in `siptrack.xcodeproj/project.pbxproj`.
- No local Swift compiler (Windows): "run the tests" means push and read the macOS CI job on the PR.
- Single-line commit messages.

## Review Focus
- Firebase not configured (test target): logging does nothing and never traps.
- The camera warm-up call (`postNightPhoto` with `warm`) fails: no `backend_call_failed`, or it drowns real failures.
- A photo confirmed by the server lookout while its call failed: counts as `photo_upload_ok`, not `_failed`.
- A retried upload: one `_started` and one outcome per attempt.
- A cancelled call or task: not reported as a failure.

---

### Task 1: Telemetry and SDK

**Files:**
- Create: `SipTrack/Core/Telemetry.swift`, `siptrackTests/TelemetryTests.swift`
- Modify: `siptrack.xcodeproj/project.pbxproj`, `SipTrack/Info.plist`

**Interfaces — Produces:**
```swift
enum TelemetryEvent: Equatable {
    case nightStarted, drinkLogged
    case photoUploadStarted, photoUploadOK, photoUploadFailed(step: String, code: String)
    case smsCodeRequested, smsCodeSent, smsVerified, smsFailed(step: String, code: String)
    case friendRequestSent, friendRequestAccepted
    case reportRequested(kind: String)
    case backendCallFailed(function: String, code: String, status: Int)
    var name: String { get }
    var parameters: [String: Any] { get }
}
enum Telemetry {
    static func log(_ event: TelemetryEvent)
    static func setUser(_ uid: String?)
    static func code(of error: Error) -> String   // "<domain>:<code>", never the message
}
```
Names: `night_started`, `drink_logged`, `photo_upload_started`, `photo_upload_ok`, `photo_upload_failed`, `sms_code_requested`, `sms_code_sent`, `sms_verified`, `sms_failed`, `friend_request_sent`, `friend_request_accepted`, `report_requested`, `backend_call_failed`. Parameter keys: `step`, `code`, `function`, `status`, `kind`. (`sms_code_sent`, not `_sent` alone.)

- [ ] **Step 1: Write the failing tests**
```swift
#expect(TelemetryEvent.nightStarted.name == "night_started")
#expect(TelemetryEvent.drinkLogged.parameters.isEmpty)
#expect(TelemetryEvent.smsFailed(step: "send", code: "x:1").parameters as? [String: String] == ["step": "send", "code": "x:1"])
let e = NSError(domain: "FIRAuthErrorDomain", code: 17010, userInfo: [NSLocalizedDescriptionKey: "+5215512345678"])
#expect(Telemetry.code(of: e) == "FIRAuthErrorDomain:17010")
Telemetry.log(.nightStarted)   // Firebase unconfigured: must return, not trap
```
Also one assertion per remaining case on its `name`.

- [ ] **Step 2:** Add the Analytics product without ad ID support to the app target (not widgets or watch). Expected product: `FirebaseAnalyticsCore`; confirm in the resolved SDK's `Package.swift`. Add `-ObjC` to the app target's Other Linker Flags. In `Info.plist` set `GOOGLE_ANALYTICS_DEFAULT_ALLOW_AD_PERSONALIZATION_SIGNALS` to `false`.
- [ ] **Step 3:** Implement `Telemetry.swift`; `log` and `setUser` return early when `FirebaseApp.app() == nil`.
- [ ] **Step 4:** Register both files, push, confirm CI is green.
- [ ] **Step 5:** Commit `feat: add Telemetry over Firebase Analytics`

### Task 2: Backend and SMS failures

**Files:** Modify `Firebase/FirebaseManager.swift`; Test `siptrackTests/TelemetryTests.swift`

**Interfaces — Consumes:** Task 1. **Produces:**
`nonisolated static func shouldReportCallFailure(function: String, data: [String: Any], error: Error) -> Bool`

- [ ] **Step 1: Failing tests:** false for `("postNightPhoto", ["warm": true])`; false for `CancellationError()` and `URLError(.cancelled)`; true for `("claimUsername", [:])` with a 500 `NSError`.
- [ ] **Step 2:** Implement it, and wrap `callFunction` so every throw passes through one `catch` that logs `backendCallFailed(function:code:status:)` (status = HTTP status, 0 if none) and rethrows the same error. `code` is `callableStatusKey` when present, else `Telemetry.code(of:)`.
- [ ] **Step 3:** `sendPhoneCode`: `smsCodeRequested` on entry, `smsCodeSent` on return, `smsFailed(step: "send")` on any throw including "not available". `confirmPhoneCode`: `smsVerified` on success, `smsFailed(step: "verify")` on throw. Both failures also go to `Crashlytics.record(error:)` behind the same `FirebaseApp.app() != nil` guard.
- [ ] **Step 4:** Call `Telemetry.setUser` where Crashlytics `setUserID` is set, including a session restored at launch.
- [ ] **Step 5:** `friendRequestSent` after `sendFriendRequest` succeeds; `friendRequestAccepted` after `respondToFriendRequest` with `accept == true`; `reportRequested(kind:)` in the private `requestReport`.
- [ ] **Step 6:** Push, CI green, commit `feat: report backend and SMS failures`

### Task 3: Nights, drinks and photo uploads

**Files:** Modify `SipTrack/State/AppState.swift` (`createEvent`, `addDrink`), `SipTrack/Social/PhotoPostCenter.swift` (`upload`, `posted`); Test: the existing photo post center tests

**Interfaces — Consumes:** Task 1. **Produces:** `PhotoPostCenter` takes `log: (TelemetryEvent) -> Void`, defaulting to `Telemetry.log`.

- [ ] **Step 1: Failing tests** with a recording `log` and the existing fake uploader: success gives `[photoUploadStarted, photoUploadOK]`; failure gives `[photoUploadStarted, photoUploadFailed]` with `step == "call"`; a failed call whose post is found stored gives `photoUploadOK` only; a retry gives two pairs.
- [ ] **Step 2:** Implement. OK is logged once from wherever the entry is marked posted (check both `posted` and `confirmIfStored`). Missing JPEG logs `photoUploadFailed(step: "read", code: "missing_file")`. Failures that are not dropped silently (`noUsername` is not a failure) also go to Crashlytics.
- [ ] **Step 3:** `nightStarted` in `createEvent`, `drinkLogged` in `addDrink` (both cover watch and widget paths).
- [ ] **Step 4:** Push, CI green, commit `feat: report nights, drinks and photo uploads`

### Task 4: Privacy and release checklist

**Files:** Modify `PrivacyInfo.xcprivacy`; Create `docs/analytics.md`

- [ ] **Step 1:** In the manifest add purpose `NSPrivacyCollectedDataTypePurposeAnalytics` to ProductInteraction, UserID and DeviceID, keeping their existing purposes.
- [ ] **Step 2:** `docs/analytics.md`: event table, forbidden data, and the owner's steps: enable Google Analytics in the Firebase project (replace `GoogleService-Info.plist` if the console issues a new one); register custom dimensions `step`, `code`, `function`, `kind`; build the SMS and photo funnels; update App Store privacy labels; update `tracksip.online/policy`.
- [ ] **Step 3:** On a TestFlight or debug build, check DebugView: one forced SMS failure, one offline photo upload, no forbidden data. This needs the owner's phone; report it as unverified until done.
- [ ] **Step 4:** Commit `docs: analytics events and privacy`

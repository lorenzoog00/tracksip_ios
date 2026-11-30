# Social hub first (app) Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** The app opens on the Social hub, whose top card starts a night or (during one) offers the camera and "+ Drink", and adding a drink from the hub always invites a photo.

**Architecture:** Small pure types carry the decisions (`AppTab.launch`, `DrinkGate`, `PhotoStamp`, `PhotoPrompt`) and are unit-tested; SwiftUI views (`HubNightCard`, `HubDrinkSheet`, `PhotoPromptCard`) sit on top of them. The drink-warning logic moves out of `ActiveEventView` so the hub and the night screen run the same checks. Photos taken here still use today's camera and stay on the phone; the photos PR swaps in the new camera and posting.

**Tech Stack:** SwiftUI, iOS 18, Swift 5 mode with default MainActor isolation, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-29-social-first-photo-posts-design.md` (sections 1, 2, 4) — on branch `feat/social-first`; read it with `git show origin/feat/social-first:docs/superpowers/specs/2026-11-29-social-first-photo-posts-design.md`.

## Global Constraints

- No local Swift toolchain: code compiles only in CI's macOS job ("Build & test (iOS Simulator)"). Re-read every line for compile errors: optional unwrapping, `@MainActor` isolation (app module defaults to MainActor; tests suites touching app types are `@MainActor`), exhaustive switches, `private` access across files.
- Every new app Swift file needs four hand-made entries in `siptrack.xcodeproj/project.pbxproj` (PBXBuildFile, PBXFileReference, the PBXGroup child list of its folder, the app target's PBXSourcesBuildPhase), each with a fresh unique 24-hex-digit ID. Every new `siptrackTests/` file needs the same four entries against the test target. Copy the shape of an existing neighbour's entries exactly.
- Tests use Swift Testing (`import Testing`, `@Test`, `#expect`), `@testable import siptrack`.
- UI copy in English, sentence case. Colours from `AppColors`; BAC shown as `String(format: "%.3f%%", bac)` coloured by `IntoxicationStage.stage(for: bac).color`, never with the stage name on photos or the hub card.
- Exact copy: "Start a night to post" · "Your photos go to friends while your night is on." · "Start night" · "Post a photo" · "+ Drink" · "Incognito · photos stay on your phone" · "{Drink} added" · "Snap the moment? It posts to your friends." · "Snap the moment? It stays on your phone." · "Take photo" · "Not now" · "Night just started" · "Friends see your posts by this name."
- The tab switch reads **Social | Nights** (Social first; Nights uses `moon.stars.fill`).
- The photo invitation shows after every drink added from the hub, at any BAC, in driving mode too, and after "drink anyway" — owner's decision. It never shows for drinks added elsewhere.
- Commit messages: one line, no body.
- Do not push; the controller pushes and reads CI.

## Review Focus

- Signing out and back in lands on Social, not the old Home (Task 1 test on `AppTab.launch`, and the RootView reset uses it).
- A driver adds a drink from the hub that crosses the warning line → the same warning sheet as the night screen, and the photo invitation only after the drink is actually logged (Task 2 tests + Task 5 flow).
- A night started from the hub keeps you on the hub instead of jumping to the Nights tab (Task 4).
- The very first drink of a night: stamp reads "Margarita · drink 1 · …", and with no drinks "Night just started" (Task 3 tests).
- A drink entry with quantity 2 counts as two drinks in "drink N" (Task 3 test).

---

### Task 1: Open on Social, "Social | Nights"

**Files:**
- Modify: `SipTrack/Views/RootView.swift` (`enum AppTab`, sign-out reset)
- Modify: `SipTrack/State/AppState.swift:47` (`selectedTab` default)
- Modify: `SipTrack/Views/Social/SocialTabIcon.swift` (`AppTabSwitcher`)
- Modify: `SipTrack/Views/Social/ChooseUsernameView.swift:52` (copy)
- Create: `siptrackTests/SocialHubTests.swift` (+ pbxproj entries)

**Interfaces:**
- Produces: `extension AppTab { static let launch: AppTab }` (= `.social`), used by `AppState.selectedTab`'s default and by RootView's sign-out reset.

- [ ] **Step 1: Write the failing test** in `SocialHubTests.swift`:

```swift
@Test func appOpensOnSocial() { #expect(AppTab.launch == .social) }
```

- [ ] **Step 2: Implement** `AppTab.launch`; `@Published var selectedTab: AppTab = .launch`; in RootView's `onChange(of: firebase.isSignedIn)` replace `appState.selectedTab = .home` with `.launch`. In `AppTabSwitcher` put `segment(.social, title: "Social", icon: "person.2.fill")` first and `segment(.home, title: "Nights", icon: "moon.stars.fill")` second; update `accessibilityTitle` so VoiceOver says "Nights". Keep every other `.home` assignment (summary, event routes, lock-screen camera) as is. ChooseUsernameView: "Friends find you by this name." → "Friends see your posts by this name."
- [ ] **Step 3: Self-check** by reading the diff for compile errors; grep that no other code compares against the switch's old title.
- [ ] **Step 4: Commit** `git commit -m "Open the app on the Social hub and rename Home to Nights in the switch"`

### Task 2: One drink gate for the hub and the night screen

**Files:**
- Create: `SipTrack/Core/DrinkGate.swift` (+ pbxproj)
- Modify: `SipTrack/Views/Event/ActiveEventView.swift` (`handleDrinkTap` uses the gate)
- Test: `siptrackTests/SocialHubTests.swift`

**Interfaces:**
- Produces:
  - `nonisolated enum DrinkGate { static func threshold(drivingMode: Bool, projectedPeak: Double, peakWithout: Double, driveWarnAt: Double, ceiling: Double?) -> (value: Double, label: String)? }` — returns `(driveWarnAt, "driving limit")` when `drivingMode && projectedPeak >= driveWarnAt`; else `(ceiling, "your ceiling")` when `projectedPeak >= ceiling && peakWithout < ceiling`; else nil. Same rules as today's `handleDrinkTap`.
  - `extension AppState { func drinkWarning(for drinkType: DrinkType, size: ServingSizeOption?, event: NightEvent) -> PendingDrinkWarning? }` — computes the inputs exactly as `handleDrinkTap` does today (projected peak with and without the drink, `drivingWarningThreshold`, `hoursToReduceBAC` floored at `bacFloor`, wait minutes ≥ 1) and returns the warning or nil. `size` is already the override (nil when it equals the default volume).

- [ ] **Step 1: Write failing tests**

```swift
@Test func driverAtOrOverTheWarningLineIsWarned() {
  #expect(DrinkGate.threshold(drivingMode: true, projectedPeak: 0.04, peakWithout: 0.04, driveWarnAt: 0.04, ceiling: nil)?.label == "driving limit")
}
@Test func ceilingWarnsOnlyOnTheDrinkThatCrossesIt() {
  #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.09, peakWithout: 0.07, driveWarnAt: 0.04, ceiling: 0.08)?.label == "your ceiling")
  #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.10, peakWithout: 0.09, driveWarnAt: 0.04, ceiling: 0.08) == nil)
}
@Test func noLimitsNoWarning() {
  #expect(DrinkGate.threshold(drivingMode: false, projectedPeak: 0.2, peakWithout: 0.1, driveWarnAt: 0.04, ceiling: nil) == nil)
}
```

- [ ] **Step 2: Implement** `DrinkGate` and the `AppState` extension (in `DrinkGate.swift`); rewrite `handleDrinkTap` as: guard active → `if let w = appState.drinkWarning(...) { pendingDrink = w } else { logDrink(...) }`. Behaviour of the night screen must not change.
- [ ] **Step 3: Self-check** the diff against the removed code line by line (same thresholds, same labels, same wait-minute rounding).
- [ ] **Step 4: Commit** `git commit -m "Move the drink warning checks into DrinkGate so every screen runs the same ones"`

### Task 3: The stamp text

**Files:**
- Create: `SipTrack/Social/PhotoStamp.swift` (+ pbxproj)
- Test: `siptrackTests/SocialHubTests.swift`

**Interfaces:**
- Produces: `nonisolated struct PhotoStamp: Equatable { var drinkName: String?; var drinkIcon: String?; var drinkNumber: Int; var bac: Double?; var text: String { get } }` with
  - `nonisolated static func text(drinkName: String?, drinkNumber: Int, bac: Double?) -> String` — `"Margarita · drink 3 · 0.061%"`, without BAC `"Margarita · drink 3"`, with `drinkNumber == 0` or no name `"Night just started"`.
  - `@MainActor static func make(eventId: String, entries: [DrinkEntry], drinkTypes: [DrinkType], bac: Double, showBAC: Bool) -> PhotoStamp` — last entry of the event by timestamp gives name and icon (`DrinkType.name`, `DrinkType.icon`); `drinkNumber` = sum of `quantity` over the event's entries; `bac` nil when `showBAC` is false.

- [ ] **Step 1: Write failing tests**

```swift
@Test func stampReadsDrinkNumberAndBAC() { #expect(PhotoStamp.text(drinkName: "Margarita", drinkNumber: 3, bac: 0.0614) == "Margarita · drink 3 · 0.061%") }
@Test func stampWithoutBAC() { #expect(PhotoStamp.text(drinkName: "IPA", drinkNumber: 2, bac: nil) == "IPA · drink 2") }
@Test func stampBeforeAnyDrink() { #expect(PhotoStamp.text(drinkName: nil, drinkNumber: 0, bac: 0) == "Night just started") }
@Test func doubleEntryCountsTwice() // make(...) over entries [beer ×1, margarita ×2] → drinkNumber 3, drinkName "Margarita"
```

- [ ] **Step 2: Implement.**
- [ ] **Step 3: Commit** `git commit -m "Add PhotoStamp, the drink, number and BAC line photos and the hub share"`

### Task 4: The hub's top card and + Drink

**Files:**
- Create: `SipTrack/Views/Social/HubNightCard.swift` (+ pbxproj)
- Create: `SipTrack/Views/Social/HubDrinkSheet.swift` (+ pbxproj)
- Modify: `SipTrack/Views/Social/FeedView.swift` (card at the top of the `LazyVStack`, above "You" cards)
- Modify: `SipTrack/Views/Event/CreateEventView.swift` (`var staysOnHub = false`; when true, skip setting `pendingEventRoute`)

**Interfaces:**
- Consumes: `PhotoStamp.make`, `appState.drinkWarning`, `OverLimitWarningSheet`, `DrinkPickerList`, `NightCameraPicker`, `NightPhotoStore.save`, `appState.nightPhotoRevision`.
- Produces: `struct HubNightCard: View` with `let onDrinkLogged: (DrinkType) -> Void` (Task 5 hooks the invitation onto it); `struct HubDrinkSheet: View` with `let event: NightEvent` and `let onLogged: (DrinkType) -> Void`.

- [ ] **Step 1: Build `HubNightCard`** with three states from `appState.activeEvent`:
  - none → camera glyph, "Start a night to post", "Your photos go to friends while your night is on.", accent "Start night" button → sheet `CreateEventView(staysOnHub: true)`.
  - live, not incognito → 62 pt round accent camera button with "Post a photo" under it; status line = `PhotoStamp.make(...).text` with the BAC part in stage colour plus "● {elapsed}" in `AppColors.success` (elapsed via `FriendNightFormat.duration`); outlined "+ Drink" button. Status line tap → `appState.pendingEventRoute = .event(event.id)`.
  - live, incognito → same, with "Incognito · photos stay on your phone" instead of "Post a photo".
  - Camera button → `fullScreenCover` with `NightCameraPicker`, saving via `NightPhotoStore.save(image, eventId:)` (stays on the phone until the photos PR).
  - Refresh BAC on `appState.bacTick` the way `ActiveEventView.currentBAC` does. VoiceOver labels on the camera button ("Post a photo" / "Take photo") and status line.
- [ ] **Step 2: Build `HubDrinkSheet`**: `NavigationStack` with `DrinkPickerList(event:drinkTypes: appState.allDrinkTypes, onPick:onPickSized:)`, Cancel at top left; a pick runs `appState.drinkWarning`; nil → `appState.addDrink(...)` like `ActiveEventView.logDrink`, dismiss, `onLogged(dt)`; a warning → `OverLimitWarningSheet` with the same five callbacks as the night screen, "drink anyway" logging and calling `onLogged`.
- [ ] **Step 3: Wire** `HubNightCard` into `FeedView` above `mine`; `CreateEventView(staysOnHub:)`.
- [ ] **Step 4: Self-check** the diff for compile errors and that the night screen's own flows are untouched.
- [ ] **Step 5: Commit** `git commit -m "Put a start-a-night or camera and + Drink card at the top of the Social hub"`

### Task 5: The photo invitation

**Files:**
- Create: `SipTrack/Views/Social/PhotoPromptCard.swift` (+ pbxproj)
- Modify: `SipTrack/Views/Social/HubNightCard.swift`
- Test: `siptrackTests/SocialHubTests.swift`

**Interfaces:**
- Produces: `nonisolated enum PhotoPrompt { static let visibleSeconds: Double = 10; static func copy(drinkName: String, incognito: Bool) -> (title: String, message: String) }` → `("Margarita added", "Snap the moment? It posts to your friends.")`, incognito message `"Snap the moment? It stays on your phone."`. `struct PhotoPromptCard: View` with `title`, `message`, `onTakePhoto`, `onDismiss`.

- [ ] **Step 1: Write failing tests**

```swift
@Test func promptCopyPostsToFriends() { #expect(PhotoPrompt.copy(drinkName: "Margarita", incognito: false) == (title: "Margarita added", message: "Snap the moment? It posts to your friends.")) }
@Test func promptCopyInIncognito() { #expect(PhotoPrompt.copy(drinkName: "IPA", incognito: true).message == "Snap the moment? It stays on your phone.") }
```

(Compare tuple fields separately if tuple `==` won't compile in `#expect`.)

- [ ] **Step 2: Implement the card**: rounded `AppColors.surfaceElevated` card with a 1 pt accent border, 46 pt accent camera circle wrapped in a ring that runs down over `PhotoPrompt.visibleSeconds`, title, message, "Not now" (outlined) and "Take photo" (accent). Appears with a spring scale-up from the camera button (opacity fade under Reduce Motion) and `Haptics.shared.play(.light)`. Auto-dismisses after `visibleSeconds`, cancelled if either button is tapped.
- [ ] **Step 3: Wire** into `HubNightCard`: the `onLogged` from `HubDrinkSheet` sets the prompt's drink; "Take photo" opens the same camera cover; "Not now" or timeout clears it. Only the hub's own drinks trigger it.
- [ ] **Step 4: Commit** `git commit -m "Invite a photo after every drink added from the hub"`

### Task 6: Notice and undo polish (from Task 4's review)

**Files:**
- Modify: `SipTrack/Constants/AppNotice.swift` (`NoticeCenter` / notice hosts)
- Modify: `SipTrack/Views/RootView.swift` (the moved "Heads up" / "Water break" presenters)
- Modify: `SipTrack/Views/Social/PhotoPromptCard.swift`, `SipTrack/Views/Social/HubNightCard.swift`
- Test: `siptrackTests/SocialHubTests.swift`

**Interfaces:**
- Produces: only the most recently appeared notice host renders the current notice (a host stack in `NoticeCenter`), so a notice raised inside a sheet (the custom-size "How many milliliters?" field in the hub's + Drink sheet) is shown and focused once, in the sheet. The water nudge never replaces a pending "Heads up": RootView shows it only when `activeWarnings` is empty, or right after "Got it". The invitation card carries a small "Undo" that removes the drink just added from the hub (the app's existing undo for that entry) and closes the card. Voice Control input labels: "+ Drink" → `["Drink", "Add a drink"]`; incognito camera → `["Take photo", "Camera"]`.

- [ ] **Step 1: Write failing tests** for the pure parts: `NoticeHostStack` (push A, push B → B renders; pop B → A renders) and `WarningQueue.shouldShowWaterNudge(activeWarnings:)` (false while warnings are pending).
- [ ] **Step 2: Implement.**
- [ ] **Step 3: Commit** `git commit -m "Show each notice once on the top host, let safety warnings win over the water nudge, and undo a hub drink from the invitation"`

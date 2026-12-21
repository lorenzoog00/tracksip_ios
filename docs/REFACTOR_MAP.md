# Refactor map

Read-only audit of the working tree on `test/all-prs` (dev with PRs #224, #228, #229 and #230 merged in), 2026-12-21. PR #225 (`claude/reports-store`) is **not** in this branch. It is called out wherever it changes the picture.

How it was measured: a script that strips comments, collects the top-level types of each file, and counts whole-word references across `SipTrack/`, `Firebase/`, `SipTrack Watch Watch App/`, `SipTrackWidgets/` and `SipTrackActivityKit/` (production), then across `siptrackTests/` and `siptrackUITests/` (tests). Lock counts use the regexes of `scripts/architecture-lock.py`. This is a word-match analysis and not a compiler, so every "dead" item comes with a confidence level.

## 0. Where the lock stands

`python3 scripts/architecture-lock.py` on this branch:

| count | now | baseline |
|---|---:|---:|
| fixed_font_sizes | 226 | 577 |
| color_hex | 47 | 108 |
| literal_corner_radii | 71 | 224 |
| literal_paddings | 243 | 608 |
| shared_in_views | 99 | 165 |
| task_sleep_in_views | 34 | 47 |
| firebase_imports_outside_services | 8 | 12 |
| app_state_in_features | 16 | 19 |
| ui_imports_in_core_models | 0 | 9 |
| app_state_lines | 1827 | 2632 |
| **swift_lines** | **53,610** | **53,143 (fails, +467)** |

All the style offenders are in `SipTrack/Views/` plus two files of `SipTrack/Constants/`. Features, DesignSystem, Core, Services, Social and Models have **zero**.

| where | font | hex | radius | padding |
|---|---:|---:|---:|---:|
| `SipTrack/Views/` | 219 | 28 | 65 | 221 |
| `Constants/AppColors.swift` + `Constants/AppNotice.swift` | 7 | 19 | 6 | 22 |

`swift_lines` fails on this combined branch only because the merged in-flight PRs add lines together. Each PR is checked against its own base.

---

## 1. Every file in `SipTrack/Views/`

50 Swift files, 15,253 lines (plus an empty `siptrack-Bridging-Header.h`).

Lock column: **F**ont.system(size:) / **H**ex / corner **R**adius / **P**adding / **S** `.shared` / **Sl** `Task.sleep`, numbers only when non-zero.
State column: **AS** = names `AppState` / `appState`; **FB** = imports a Firebase module; **FM** = calls `FirebaseManager.shared`.

### Root, tabs, shell

| File | Lines | What it is | Used by (outside the file) | Replacement in Features? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `AppTabBar.swift` | 1136 | The floating bottom bar, its lens, the live-night pill and its slot, the tab/tap/claim logic types (`AppTabTap`, `AppTabBarLayout`, `AppTabBarCovers`, `AppTabBarVisibility`, `KeyboardPresence`…) | `AppTabsView`, `SocialRootView` (`AppTabBarCovers`), `ActivityView` (`AppTabBarMaterial`); `AppTab` (RootView) from `Navigation/Router`, `DeepLink`, `Services/Monitoring` | None | F2 P5 S4 Sl3 | AS (activeEvent, bacTick, currentBAC) | `AppTabBarTests` (38 tests), `TabBarScreenshotTests` |
| `AppTabsView.swift` | 533 | The four tabs with their stacks, `AppTabBarHost` (presents the camera and the New Night sheet), Search root, backdrop; `private extension AppState { centerTap }` | `RootView` | None | F5 R2 P5 S8 Sl1 | AS (7 members) | none |
| `RootView.swift` | 674 | App root: `RootScreen` decision, **`RouteDestinationView` (the Route→screen table)**, `AppTab`, consent prompt, update wall, `RestoringProfileView`, App Store tap | `SipTrackApp`; `RouteDestinationView` from `AppTabsView`, `RouteDestinations`, `SummaryView`; `RestoringProfileView` from `Features/Onboarding/OnboardingView`; `AppTab` widely | None (Router/Route already in `Navigation/`) | F5 R1 P3 **S17** **Sl6** | AS (20 members), FM (`setNotificationPref`) | `SocialHubTests` (`RootScreen`, `ConsentTiming`), `SettingsCharacterizationTests`, `RouterTests` |
| `LaunchCover.swift` | 148 | Launch logo cover and the `LaunchFeedState` singleton (feed readiness ↔ logo ↔ Night over) | `RootView`, `NightOverView`, `SocialRootView` | None | S3 Sl1 | AS | `SocialHubTests` (`LaunchCover`, `LaunchReadiness`) |
| `GuideHighlight.swift` | 16 | `.guideHighlight()`: the Getting Started ring | `Features/Drinks/DrinksContent`, `DrinkFormContent`; `NightGlass`, `ActiveEventView`, `CreateEventView`, `DrinkPickerList` | Belongs in DesignSystem (uses `AppColors.accentWarm`, default radius `10`) | (default radius literal, not matched) | — | none |
| `Settings/RouteDestinations.swift` | 44 | `navigationDestination(for: Route)` for the Settings/Search stacks + `OpenOnNights` backstop | `Features/Settings/SettingsScreen`, `AppTabsView` | Belongs in `Navigation/` | Sl1 | — | none |
| `Settings/AppState+Settings.swift` | 17 | `AppState.updateSetting` / `settingBinding`: forwards to `profileStore` | 8 Settings/Onboarding feature files (see §3) | **`ProfileStore.updateSetting` already exists**: the file is a pure forwarder | — | AS | `SettingsCharacterizationTests`, `SettingsLogicTests`, `ProfileStoreTests` |
| `siptrack-Bridging-Header.h` | 4 | Empty bridging header | `SWIFT_OBJC_BRIDGING_HEADER` in 2 build configs of the pbxproj | n/a: **dead** | — | — | — |

### Night (live night, new night, end of night)

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| ~~`Event/ActiveEventView.swift`~~ moved in B3 to `Features/Night/NightScreen.swift`, `NightBanners`, `DrinkWarningSheet`, `FoodSheet`, `DriveCountdown` | 854 | The live night screen; also `PendingDrinkWarning`, `DriveCountdown`, drive/target banners, drink/water toasts, `OverLimitWarningSheet` | `RootView` (Route `.event`/`.guidedEvent`); `PendingDrinkWarning` from `Core/DrinkGate`; `DriveCountdown` from `NightGlass` | Partly: "How am I going?" already moved to `Features/Night/NightProgressContent` | **F40** H2 R15 **P33** S4 | AS (22 members) | `NightProgressScreenshotTests`, `SocialHubTests` (`DriveCountdown`); behaviour pinned by `NightCharacterizationTests` (27 tests, via AppState) |
| ~~`Event/NightGlass.swift`~~ moved in B3 to `Features/Night/NightGlass.swift`, `NightDial`, `NightLogRow`, `DrinkTime`, `DrinkTimeBar`, `NightLogItem` | 788 | Night hero: glass, wave, dial (`QuickPicks`), drink time bar and turtle, action row, `NightLogItem`/`NightLogRow`, drink drawer | `ActiveEventView`, `NightOverView` (`GlassShape`, `NightWave`), `NightLogRemoval` | None | F21 H2 R4 P4 Sl2 | AS (allDrinkTypes) | `NightHeroScreenshotTests`, `BACCalculatorKineticsTests` + `TabBarScreenshotTests` (`DrinkTime`) |
| ~~`Event/DrinkPickerList.swift`~~ moved in B3 to `Features/Night/DrinkPickerScreen.swift`, `PourBuzz`, `PressableTile` | 481 | Drink grid with filters, tiles, hold-to-pour haptic | `NightGlass` | None (`Features/Drinks` is the catalogue, not the picker) | F11 H4 R4 P7 S5 Sl3 | AS (entries, isFavorite, quickPicks) | none (`QuickPicksTests` covers `Core/QuickPicks`) |
| `Event/CreateEventView.swift` | 527 | New Night sheet: name, goal ceiling meter, location, driving limit | `AppTabsView` (centre button), `Features/Onboarding/GettingStartedView` | None | **F29** R10 P13 S3 | AS (activeEvent, createEvent, userProfile) | none |
| `Event/NightOverView.swift` | 506 | "Night over" animation + `NightOverHost` | `RootView` | None (logic in `Core/NightOver`) | F15 P4 S4 Sl1 | AS (nightEnding…) | `NightOverTests` cover `Core/NightOver` only |
| ~~`Event/NightBACChart.swift`~~ moved in B3 to `Features/Night/NightBACChartData.swift`, `NightBACChartCard` | 450 | Swift Charts BAC card: `NightBACChartData`, `NightBACChartCard`, plot, selection | **Features**: `Night/NightChartSheet`, `Night/NightProgressSnapshot`, `Social/LiveNowRow`; Views: `FriendNightView`, `FeedPostCard`, `SummaryView` | It is a **shared component** that features already use. Move it, don't replace it. | R1 P4 (29 `AppColors`) | — | `NightBACChartTests`, `FriendLinkTests` |
| ~~`Event/NightStatsSheet.swift`~~ moved in B3 to `Features/Night/NightProgressScreen.swift` | 78 | Host of "How am I going?": reads AppState, draws `NightProgressContent` | `ActiveEventView` | **Content already in `Features/Night`**: only the host is left | — | AS | `NightProgressScreenshotTests` |
| ~~`Event/NightLogRemoval.swift`~~ moved in B3 to `NightActions.remove` (`Features/Night/NightActions.swift`) | 32 | Delete drink/water/food with Undo toast | `ActiveEventView`, `NightStatsSheet` | Logic for `NightStore` | S2 | AS | none directly (restore paths pinned in `NightCharacterizationTests`) |
| ~~`Event/DrinkType+Color.swift`~~ moved in B3 to `DesignSystem/DrinkType+Color.swift` | 16 | `DrinkType.color` (4 hex literals + `AppColors.accent`) | `NightGlass`, `DrinkPickerList` | DS token (`DSColor.Drink…`) | H5 | — | none |

### Home / Nights tab

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Home/HomeView.swift` | 422 | Nights tab root: reads AppState, update check, photo timers, `PeriodRing`, `NightTile`, `NightPhotoReel` | `AppTabsView` | **Content already in `Features/Nights`** (`NightsContent`, `NightCard`, `NightsActiveNightCard`, `NightsPeriodHero`): this is the host | S4 Sl1 | AS (16 members) | none (`NightsScreenshotTests` covers the content) |

### Recovery (all three move in PR #225)

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Recovery/MorningPlanDisplay.swift` | 198 | Pure copy/rules of check-in and plan + `MorningSummaryRow`; `extension AppState { morningSummaryRow, morningRecap }` | **Features**: `MorningCheckInCardContent`, `MorningCheckInContent`, `MorningCheckInScreen`, `RecoveryPlanModel`, `SummaryContent`; Views: `AIReportCard`, `SummaryView`, `RecoveryPlanView`, `MorningCheckInCard` | Logic that belongs in Features/Recovery (#225 moves it) | — | extends AS | `MorningPlanDisplayTests`, `RecoveryPlanModelTests` |
| `Recovery/RecoveryPlanView.swift` | 58 | Host of `RecoveryPlanContent`, polls for photos | `Features/Recovery/MorningCheckInScreen`, `AIReportCard`, `SummaryView` | Content in Features; host moves in #225 | S1 Sl1 | AS | `RecoveryScreenshotTests` |
| `Recovery/MorningCheckInCard.swift` | 19 | Host of `MorningCheckInCardContent` | `HomeView` | Content in Features; host moves in #225 | — | AS | `RecoveryScreenshotTests` |

### Summary / story / reports

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Summary/SummaryView.swift` | 533 | Summary host (→ `SummaryContent`) + share card (`SummaryShareCard`, `ShareHourlyChart`, `ShareMiniStat`), chart focus, PDF export | `RootView`, `ActiveEventView` | **Content already in `Features/Summary`**: host + share card remain | F13 R3 P10 S4 | AS (10 members) | none directly (`SummaryScreenshotTests` covers the content) |
| `Summary/AIReportCard.swift` | 668 | Legacy AI night report / recovery brief card, `NightReportParser`, `RecoveryAnalysisParser`, `AnalysisEKGLine`, `RecoverySeverity` colours | `Features/Summary/SummaryContent` (`SummaryAnalysisScreen` → `NightAnalysisCard`, only for nights with an **old** report), `Features/Recovery/MorningCheckInContent` (`AnalysisEKGLine`), `StoryCards` (`NightReportParser`) | Partly: `Features/Coach/CoachReportParser` parses the same "HEADING: …" format | F25 H8 R10 **P31** | AS (14 members) | none |
| `Summary/StoriesView.swift` | 524 | Story player, caption editor, curation grid, movie preview | `RootView` (Route `.stories`), `SummaryView` | None | F2 R1 P8 **S9** | AS | none (`NightStoryTests` covers `Core/NightStory`) |
| `Summary/StoryCards.swift` | 352 | Story cards, spine, end card, `NightPhotoFrame`, `PhotoFraming` | `StoriesView`, `Services/StoryVideoExporter` (`StoryCardView`) | None | F2 R1 P7 Sl1 | — | `PhotoFramingTests` |
| `Summary/NightReportPDF.swift` | 381 | PDF page of a night + **`ShareSheet`** (generic UIKit share wrapper) | `SummaryView`; `ShareSheet` from **Features**: `Friends/FriendsHost`, `FriendsScreen`, `YourCodeSheet`; `StoriesView` | None; `ShareSheet` belongs in DesignSystem/Components | F16 H6 R4 P20 | — | none |
| `Summary/RecoveryBriefCard.swift` | 1 | Comment only | nobody | **dead** (#225 deletes it) | — | — | — |

### Camera

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Camera/NightCameraView.swift` | 1007 | BeReal-style camera screen, `NightPhotoCapture` (save/post), `NightCameraPresence`, `PhotoPosting`, `PhotoNoticeGate`, preview hosting | `AppTabsView`, `Navigation/LockScreenCamera`, `Features/Social/PostPhoto`, `PostPreviewScreen`, `SipTrackApp` (`NightPhotoCapture`), `Constants/AppNotice` | None | F5 R1 **P20** **S16** Sl2 | AS (12 members), FM (`warmPostNightPhoto`), `PhotoPostCenter.shared` | `PhotoPostsTests`, `PostingScreenshotTests` |
| `Camera/DualCamera.swift` | 646 | AVFoundation dual-capture controller (no SwiftUI view) | `NightCameraView`; `DualCaptureLayout` from `Features/Social/PostPhoto`, `Social/PhotoPostCenter`, `PostPreviewScreen` | Not a view: belongs in `Services/Camera` | clean | — | `PhotoPostsTests` (`DualCaptureLayout`, `CapturePair`) |
| `Camera/PostPreviewScreen.swift` | 374 | Shot preview with Post button; `TakenShot`, `PostProgress`, `PostWarmUp` | `NightCameraView`; `PostWarmUp` from `Firebase/FirebaseManager` (Firebase layer depends on a View file) | None | F1 R1 P8 S1 Sl1 | — | `PostingScreenshotTests`, `PhotoPostsTests` |

### Social / friends

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Social/ActivityView.swift` | 608 | Bell list + `ActivityBellButton`, `ActivityBellFace`, `ActivityBadge`, thumbnails | `SocialRootView`; bell/badge from `AppTabBar` | None | F4 R1 P16 S3 Sl2 | `FeedPhotoLoader.shared` | none |
| `Social/SocialRootView.swift` | 399 | Social tab: username gate → feed; `PhotoRejectionNotice` | `AppTabsView` | None (`FeedStore` exists) | S3 Sl4 | AS | `SocialHubTests` (`SocialRootStage`) |
| `Social/FeedPostCard.swift` | 412 | Shared-night post card (mini curve, drink chips) | `Features/Friends/FriendProfileScreen` only | Superseded in the feed by `Features/Social/PostCard`; still the profile's night list | F3 P3 | — | none |
| `Social/AddPhoneView.swift` | 366 | Add/verify phone number | **Features**: `Friends/FriendsScreen`, `Onboarding/OnboardingView`, `Settings/Account/AccountScreen`; `SocialRootView` | Already on the DS (16 DS refs, 0 offenders): **move only** | clean | — | none (`PhoneEntryTests` cover `Social/PhoneEntry`) |
| `Social/ActivityPhotoView.swift` | 325 | A photo opened from the bell or a push: card + comments; reads Firestore directly | `ActivityView`, `SocialRootView` | None | S2 Sl2 | AS, **FB (`FirebaseFirestore`)**, FM | none |
| `Social/FeedView.swift` | 285 | Feed host → `SocialFeedContent` | `SocialRootView` | **Content already in `Features/Social`**: host | S2 | AS | none (`SocialFeedLogicTests` on content) |
| `Social/NightThreadSheet.swift` | 198 | Comments sheet host → `CommentsSheetContent` | `FeedView`, `ActivityPhotoView` | Content in `Features/Social/Comments`: host | Sl1 | — | none (`ThreadStoreTests`, `NightThreadTests`) |
| `Social/FriendNightView.swift` | 166 | A friend's shared night (chart, timeline, stats) | `Features/Friends/FriendProfileScreen`, `FeedView`, `ActivityPhotoView` | None | F1 R1 P6 | — | none |
| `Social/ChooseUsernameView.swift` | 149 | Claim a username (+ photo) | **Features**: `Onboarding/OnboardingView`, `Settings/Account/AccountProfileGroups`; `AppTabsView`, `SocialRootView` | Already on the DS: **move only** | clean | — | none (`UsernameHintTests`) |
| `Social/FriendActionDialogs.swift` | 145 | `FriendActionCoordinator` (block/report/remove dialogs) | **Features**: `Friends/AddFriendSheet`, `FriendProfileScreen`, `FriendsHost`; `ActivityPhotoView`, `FeedView`, `NightThreadSheet` | None: belongs in Features/Friends | S1 | FM (`reportPost`) | `PhotoPostsTests` |
| `Social/PhotoPostCard.swift` | 79 | Post host: holds `ThreadStore`, draws `Features/Social/PostCard` | `FeedView`, `ActivityPhotoView` | Content in Features: host | — | — | none |
| `Social/HubNightCard.swift` | 78 | **Misnamed**: `NightGoneCover`, `HubCardPressStyle`, `PhotoNudgeRing` | `AppTabsView`, `AppTabBar`, `NightCameraView`, `PostPreviewScreen`, `ActivityView` | `HubCardPressStyle` ≈ DS button style | F1 P2 Sl1 | — | none |
| `Social/AvatarView.swift` | 77 | `AvatarView` + `ProfileNameLabel` (**unused**) | `AppTabBar`, `ActivityView`, `FeedPostCard`, `FriendNightView` | **`DSAvatar` exists** | F4 H1 | — | none |
| `Social/CountryPickerView.swift` | 72 | Phone country picker | `AddPhoneView` | Move with `AddPhoneView` | F2 | — | none |
| `Social/MessageComposer.swift` | 43 | `MFMessageComposeViewController` wrapper | `Features/Friends/FriendsHost` | Move to Features/Friends | — | — | none |
| `Social/CheersCover.swift` | 42 | ¡Salud! host (holds the photo's thread) | `FeedView` | Views in `Features/Social/CheersViews`: host | — | — | none (`CheersLogicTests`) |
| `Social/SocialTabIcon.swift` | 13 | **Misnamed**: global `showSocialNotice()` → `NoticeCenter.shared` | `Features/Social/ThreadStore` (default arg), `FriendActionDialogs`, `ChooseUsernameView` | Should be an injected notice service | S1 | — | none |

### Thin bridges (AppState → feature screen)

| File | Lines | What it is | Used by | Replacement? | Lock | State | Tests |
|---|---:|---|---|---|---|---|---|
| `Drinks/DrinksView.swift` | 26 | `DrinksView`, `EditDrinkView`: pass favourites/calories into `DrinksScreen` / `DrinkFormScreen` | `RootView`, `ActiveEventView`, `DrinkPickerList`, `NightGlass` | **Screens exist**; only needs `ProfileStore` (already in the environment) | — | AS | via `CoachGoalsDrinks*Tests` |
| `Coach/CoachView.swift` | 17 | Passes nights, peak, totals into `CoachReportsScreen` | `RootView` | **Screen exists**; needs nights from a store | — | AS | via `CoachGoalsDrinks*Tests` |
| `Challenges/ChallengesView.swift` | 13 | Passes nights/entries into `GoalsScreen` | `RootView` | **Screen exists**; needs nights from a store | — | AS | via `CoachGoalsDrinks*Tests` |
| `Profile/PhotoReviewView.swift` | 257 | Hidden admin photo review | `Features/Settings/Help/HelpScreen` | None | F12 R5 P12 S2 (19 `AppColors`) | FM (`listPendingPhotos`, `reviewPhoto`) | `PhotoReviewTests` (pure parts) |

### Reverse dependencies: Features and other layers that still need `Views/`

These are what keep "delete the old file" from being a one-line change:

| Views type | Needed by (outside Views) |
|---|---|
| `NightBACChartData`, `NightBACChartCard` | `Features/Night/NightChartSheet`, `NightProgressSnapshot`, `Features/Social/LiveNowRow` |
| `MorningPlanDisplay` | 5 files of `Features/Recovery` + `Features/Summary/SummaryContent` |
| `NightAnalysisCard`, `AnalysisEKGLine` | `Features/Summary/SummaryContent`, `Features/Recovery/MorningCheckInContent` |
| `RecoveryPlanView` | `Features/Recovery/MorningCheckInScreen` |
| `AddPhoneView`, `ChooseUsernameView` | `Features/Onboarding/OnboardingView`, `Friends/FriendsScreen`, `Settings/Account/*` |
| `FeedPostCard`, `FriendNightView`, `FriendActionCoordinator`, `MessageComposer`, `ShareSheet` | `Features/Friends/*` |
| `CreateEventView` | `Features/Onboarding/GettingStartedView` |
| `RestoringProfileView` | `Features/Onboarding/OnboardingView` |
| `PhotoReviewView` | `Features/Settings/Help/HelpScreen` |
| `RouteDestinations` | `Features/Settings/SettingsScreen` |
| `DualCaptureLayout`, `NightCameraView` | `Features/Social/PostPhoto`, `Social/PhotoPostCenter`, `Navigation/LockScreenCamera` |
| `PostWarmUp` | `Firebase/FirebaseManager` |
| `PendingDrinkWarning` | `Core/DrinkGate` |
| `NightCameraPresence` | `Constants/AppNotice`, `Navigation/LockScreenCamera` |
| `NightPhotoCapture`, `RootView` | `SipTrackApp` |
| `AppTab` | `Navigation/Router`, `Navigation/DeepLink`, `Services/Monitoring` |
| `StoryCardView` | `Services/StoryVideoExporter` |
| `.guideHighlight`, `settingBinding`/`updateSetting`, `showSocialNotice` (extensions/free functions) | `Features/Drinks/*`, 8 `Features/Settings`/Onboarding files, `Features/Social/ThreadStore` |

`AppColors` (the legacy palette, 62 lines, a parallel copy of `DSColor`) has 434 uses, all in 25 `Views/` files plus `Constants/`. It dies with `Views/`.

---

## 2. Dead code

### High confidence: no production reference

| Item | Where | Lines | Notes |
|---|---|---:|---|
| `RecoveryBriefCard.swift` | `SipTrack/Views/Summary/` | 1 | Comment only. PR #225 deletes it: leave it to that PR. |
| `NightRecovery.swift` | `SipTrack/Models/` | 1 | Comment only ("defined in CoachReport.swift"). |
| `siptrack-Bridging-Header.h` | `SipTrack/Views/` | 4 | Empty. Delete together with the 2 `SWIFT_OBJC_BRIDGING_HEADER` lines in the pbxproj, which triggers the device archive in CI. |
| `ProfileNameLabel` | `Views/Social/AvatarView.swift:46-77` | ~32 | Declared, never used, not even in its own file. |
| `AppState.foodList(for:)` | `State/AppState.swift:1630` | 1 | Only `NightCharacterizationTests` (5 uses). Point the tests at `nightStore.food(on:)`. |

### Medium confidence: used only by tests

These are production-dead. Either the tests pin a helper that nothing ships, or the helper is a test seam. Delete them, or move them to the test target.

| Item | Where | Lines | Test users |
|---|---|---:|---|
| `PushRoute.forget(uid:)` | `Core/PushRoute.swift:169` | 1 | 1 test |
| `OutTonightCopy.timeOut(since:now:)` | `Features/Social/CheersLogic.swift:167` | 4 | `CheersLogicTests` |
| `PostStatusLabel.liveText(takenAt:now:)` | `Features/Social/PostLogic.swift:58` | 3 | 2 tests |
| `NightPhotoStore.deleteAll(eventId:)` | `Services/NightPhotoStore.swift:83` | 3 | 2 tests |
| `Invite.invitedAt(contactID:uid:)` | `Social/Invite.swift:51` | 3 | 4 tests |
| `MonitoringKey.allKeys` | `Services/Monitoring.swift:98` | 1 | 2 tests (probably a deliberate test seam: keep) |
| `DriveCountdown.isZero` | `Views/Event/ActiveEventView.swift:477` (now `Features/Night/DriveCountdown.swift`) | 1 | 1 test |
| `AppState.canRequestRecoveryBrief`, `mergedIncognito`, `cloudEndHow`, `resolveIncognito` (static) | `State/AppState.swift` | — | Used inside AppState and pinned by tests: keep, and move them with their domain |

### Low confidence: legacy flow that is probably unreachable (needs a product decision)

| Item | Lines | Why |
|---|---:|---|
| `AppState.generateAiReport`, `retryNightReport`, `generatingReportForEventId`, `failedReportEventIds`, `scheduleReportReadyNotification` (AppState 843–962) + "Analyze this night" path in `NightAnalysisCard` | ~120 | `NightAnalysisCard` is only reached through `SummaryAnalysisScreen` when `MorningSummaryRow.resolve` returns `.oldReport`, that is when the night **already has** a report. The generate/retry buttons can then only show on a failed old report. New nights get the morning plan instead. |
| `AppState.generateRecoveryBrief`, `retryRecoveryBrief`, `syncPendingRecoveries`, `generatingRecoveryForEventId`, `failedRecoveryEventIds` (1015–1130) | ~115 | Same: these serve only old recovery briefs ("new nights get a morning plan from the check-in instead of an automatic brief"). PR #225 moves them into `ReportsStore`. Decide there whether to keep only the read-only rendering of old reports. |
| `RecoveryAnalysisParser`, `NightReportParser`, `AnalysisSection` (AIReportCard.swift) | ~120 | Duplicates `CoachReportParser` (§5). Collapse to one parser after the decision above. |

### Checked and *not* dead

- Every Views type with "no users outside its file" is used inside its file (private helpers). The only top-level type with no use at all is `ProfileNameLabel`.
- `UserProfile+PhoneOnly.swift` is used by `ProfileStore.swift:145`.
- The Watch app compiles only the `SipTrack/` files listed in its `membershipExceptions`: `Core/BACCalculator`, `Core/IntoxicationStage`, `DesignSystem/IntoxicationStage+Color`, `Tokens/DSColor`, `Glance/GlanceTokens`, six `Models/` files and `Storage/AppStorage`. None of them is in `Views/`.
- The widgets extension compiles `Glance/GlanceTokens.swift`. The app compiles `SipTrackWidgets/LiveActivityIntents.swift` and `LiveActivityViews.swift`.
- Delegate methods (`locationManager…`, `session…`, `photoOutput`, `userNotificationCenter`, `messageComposeViewController`, `authorizationController`, `createProvider`) look unreferenced only because they are protocol conformances.
- `inert` fakes (`CoachContent.inert`, `DrinksContent.inert`, …) are test/preview seams by design.

---

## 3. AppState (1,827 lines)

### What is still in it, by domain → where it should go

| Domain | Lines (approx.) | Members | Target |
|---|---|---|---|
| **Forwarders** to stores already extracted | 14–61, 107, 133–134, 1661–1672 | `entries`, `waterEntries`, `foodEntries`, `undoEntry`, `undoWaterEntry` (→ `nightStore`); `coach`, `challengesStore`, `drinkCatalog`, `customDrinkTypes`, `allDrinkTypes`, `latestWeekly/MonthlyReport`, `coachReports`, `challenges`; `profileStore`, `userProfile`, `session`, `currentUserId`, `shouldShowAuth`, `isRestoringCloudProfile`, `syncFailed`; `isFavorite`, `toggleFavoriteDrink`, country-detection ×5 | Delete each forwarder once its readers read the store (most readers are in `Views/`) |
| **Nights (the events themselves)** | 14, 129–143, 291–330, 791–840, 1305–1347 | `@Published events`, `activeEvent`, `visibleEvents`, `ceiling(for:)`, `createEvent`, `endEvent`, `updateEventNotes`, `deleteEvent`, `updateEvent`, `refreshLiveState`, `nightEnding`/`nightEndingPlayed`/`nightEndingClosed`/`setNightEnding`, `cloudEndHow`, `resolveIncognito` | **NightStore** (it owns the logs but not the events yet). This is the single biggest unlock: it removes AppState from Calendar, Stats, Goals, Coach, EditEntry, Help, GettingStarted. |
| **Logging (entries, water, food) + their side effects** | 1348–1499, 1576–1631 | `addDrink`, `updateEntry`, `restoreEntry`, `deleteEntry`, `removalImpact`, ceiling latch, `undoLastEntry`, `addWater`, `undoLastWaterEntry`, `deleteWaterEntry`, `restoreWaterEntry`, `addFoodEntry`, `deleteFoodEntry`, `restoreFoodEntry`, `foodList`, `quickPicks` | Data → **NightStore** (already holds the arrays). Effects (haptics, warnings, live activity, watch, shared night) → a **LiveNightController** (or `NightSession`) that observes NightStore |
| **Live night engine** | 94, 330–543, 1500–1575, 1674–1688 | `bacTick` + `bacTimerTask` timer, `startBACRefreshTimer`, `hasFiredCeilingCrossing`/`checkCeilingCrossing`, Live Activity (`startLiveActivity`, `updateLiveActivity`, `lockScreenQuickDrinks`, `lockScreenPushSamples`, `latestDrinkForLockScreen`), idle nights (`idleSince`, `reportNightActivity`, `refreshIdleReminder`, `endIdleNight`, `stillOut`), water reminder, `activeWarnings`, `showWaterNudge`, `checkWarnings`, `dismissWarnings`, `dismissWaterNudge` | **LiveNightController** (new, `Features/Night/`) over NightStore + a `LiveActivityService` |
| **BAC reads** | 1777–1827 | `projectedBAC`, `projectedPeakBAC`, `currentBAC`, `totalDrinks`, `peakBAC`, `totalCalories`, `showsCalories`, `shownReport`; extensions elsewhere: `nightReview(for:)` (Core/NightReview), `drinkWarning(for:)` (Core/DrinkGate) | **NightStore** read API (all already delegate to `NightStats`). `showsCalories` → ProfileStore. |
| **Photo nudge** | 565–566, 1382–1419 | `photoNudge`, `nudgePhoto`, `photoTaken`, `setPhotoNudge`, `photoNudgeUntil`, `nightPhotoRevision` | Camera block: a `NightPhotoStore`/camera store |
| **Reports: AI night report, recovery brief, morning plan, coach notifications** | 71–90, 110–124, 841–1304 | `generatingReportForEventId`, `failedReportEventIds`, `nightRecoveries`, `generatingRecoveryForEventId`, `failedRecoveryEventIds`, `reportErrorMessage`, `morningPlans`, `buildingMorningPlanFor`, `morningPlanFailed`, `morningPlanUnavailable`, `generateAiReport`, `scheduleReportReadyNotification`, `scheduleCoachReportReminders`, `scheduleCoachReportNotification`, `recoverySeverity`, `generateRecoveryBrief`, `syncPendingRecoveries`, `scheduleRecoveryNotification`, `morningCheckInEventId`, `requestMorningPlan`, `refreshMorningPlan`, `restoreMorningPlans`, `storeMorningPlan`, morning notifications ×3, `setAIReportsEnabled`, `checkAndGenerateAutoReports`, `retryNightReport`, `retryRecoveryBrief` | **ReportsStore**: **PR #225 does exactly this** (−471 lines of AppState). Coach notification scheduling → CoachStore. `setAIReportsEnabled` → ProfileStore + CoachStore. |
| **Social sync: shared night and profile stats** | 544–790 | `hasSocialProfile`, `postingIdentity`, `lastSentSharedNight`, `sharedNightGeneration`, `mergedIncognito`, `sharedNightEvent`, `deleteSharedNightRemotely`, `deleteEndedSharedNightRemotely`, `unexpiredSharedNight`, `ensureEndedCopy`, `syncSharedNight`; `lastProfileStats`, `profileStatsDeleted/Generation/CheckedAt/Held`, `shareStatsWithFriends`, `setShareStatsWithFriends`, `publishProfileStats`, `deleteProfileStatsRemotely`, `resetProfileStatsSession` | **SharedNightPublisher** + **ProfileStatsPublisher** (Features/Social or Services/Social), driven by NightStore changes and the `SocialService` |
| **Lifecycle / sync** | 101–103, 144–290, 1689–1776 | `monitoring`, `onReset`, `localDataReady`, `protectedDataAvailable`, `unlockCancellable`, `init`, `clearSignedOutAccount`, `startUp`, `loadAfterUnlock`, `resetProfile`, `loadAll`, `refreshFromFirebase`, `refreshOnForeground`, `push`, `retrySync`, `applyCloudData`, `hasAppliedCloudData` | **AppContainer** (startup, unlock, sign-out reset) + **SessionStore** (`push` queue, `retrySync`); `applyCloudData` split into one `apply(cloud:)` per store |

### `extension AppState` outside `State/`

| File | Member | Move to |
|---|---|---|
| `Core/NightReview.swift` | `nightReview(for:now:)` | NightStore (Core must not know AppState) |
| `Core/DrinkGate.swift` | `drinkWarning(for:size:event:)` (returns `PendingDrinkWarning`, a type of `Views/Event/ActiveEventView`, now `Core/DrinkGate`) | NightStore / LiveNightController; move `PendingDrinkWarning` into `Core/DrinkGate` |
| `Views/Recovery/MorningPlanDisplay.swift` | `morningSummaryRow`, `morningRecap` | ReportsStore (#225 does it) |
| `Views/Settings/AppState+Settings.swift` | `updateSetting`, `settingBinding` | ProfileStore (`updateSetting` already exists; add `binding(_:)`) |
| `Views/AppTabsView.swift` | `private centerTap(signedIn:)` | the tab bar's own model |

Files outside Views/Features that name AppState in code: `Core/NightReview`, `Core/DrinkGate`, `Core/WatchBridge`, `Core/NightPhotoRecovery`, `Navigation/LockScreenCamera`, `Social/FriendsStore` (2), `App/AppContainer` (3), `SipTrackApp`. The lock does not count `Core → AppState`, but it is the same layering problem.

### `app_state_in_features`: the 16 files

| Feature file | What it reads from AppState | Why it still does | Fix |
|---|---|---|---|
| `Settings/SettingsScreen.swift` | `settingBinding`, `userProfile` | Settings forwarders live on AppState | ProfileStore binding (block **B1**) |
| `Settings/WhoSeesWhat/WhoSeesWhatScreen.swift` | `settingBinding`, `shareStatsWithFriends`, `setShareStatsWithFriends` | Stats sharing publishes profile stats (AppState social sync) | ProfileStore + a `onShareStatsChanged` hook into the publisher (B1, then B11) |
| `Settings/YourNight/DrinkDriveLimitScreen.swift` | `updateSetting`, `settingBinding`, `userProfile` | forwarders | B1 |
| `Settings/YourNight/BodyScreen.swift` | `userProfile`, `updateSetting`, `settingBinding` | forwarders | B1 |
| `Settings/YourNight/CoachScreen.swift` | `userProfile`, `setAIReportsEnabled` | AI reports toggle also schedules reports | ProfileStore + CoachStore/ReportsStore (after #225) |
| `Settings/YourNight/LockScreenDrinksScreen.swift` | `userProfile`, `allDrinkTypes`, `updateUserProfile` | forwarders | ProfileStore + DrinkCatalogStore (B1) |
| `Settings/Notifications/NotificationsScreen.swift` | `userProfile`, `settingBinding`, `showsCalories` | forwarders | B1 |
| `Settings/Notifications/WaterRemindersSection.swift` | `updateSetting`, `settingBinding`, `userProfile` | forwarders (the reminder refresh is in `ProfileStore.onSave`) | B1 |
| `Settings/Notifications/NotificationNumbers.swift` | `AppState` as a type (2×) | builds numbers from AppState | take values (B1) |
| `Settings/Help/HelpScreen.swift` | `currentUserId`, `events`, `nightPhotoRevision` | nights + photo revision only on AppState | SessionStore + NightStore (B2) |
| `Onboarding/OnboardingView.swift` | `userProfile`, `updateSetting`, `updateUserProfile`, `isRestoringCloudProfile`, `currentUserId` | forwarders | ProfileStore + SessionStore (B1) |
| `Onboarding/GettingStartedView.swift` | `showsCalories` ×6, `activeEvent`, AppState type ×2 | active night only on AppState | ProfileStore + NightStore (B2) |
| `Calendar/CalendarScreen.swift` | `visibleEvents`, `totalDrinks`, `totalCalories`, `peakBAC`, `showsCalories` | nights only on AppState | NightStore (B2) |
| `Stats/StatsScreen.swift` | `events`, `entries`, `userProfile`, `showsCalories`, `allDrinkTypes` | nights only on AppState | NightStore + ProfileStore + DrinkCatalogStore (B2) |
| `Entry/EditEntryScreen.swift` | `updateEntry`, `events`, `allDrinkTypes` | entry edit has side effects in AppState | NightStore / LiveNightController (B2) |
| `Recovery/MorningCheckInScreen.swift` | `morningPlans`, `buildingMorningPlanFor`, `morningPlanFailed`, `morningPlanUnavailable`, `requestMorningPlan`, `morningRecap`, `userProfile`, `events` | reports in AppState | **ReportsStore (#225)** |

(`DrinkCatalogStore`, `ChallengesStore`, `CoachStore`, `ProfileStore`, `NightStore`, `NightProgressSnapshot`, `StatsData` and `SessionStore` mention `AppState` only in comments, so they don't count.)

Expected effect: B1 removes 10 of the 16, B2 removes 5 more, and #225 removes the last one. That brings the count to **0**.

Note: `NightStore` is **not** in the SwiftUI environment yet (`SipTrackApp` injects `coach`, `challengesStore`, `drinkCatalog`, `session`, `profile`, but not `nightStore`). Injecting it is step one of B2.

---

## 4. Firebase outside Services, and `.shared` in Views

### `firebase_imports_outside_services` (8 files)

| File | Imports | What it uses | Fix |
|---|---|---|---|
| `SipTrack/SipTrackApp.swift` | FirebaseCore, FirebaseAppCheck, FirebaseAuth | `FirebaseApp.configure()`, the App Check provider factory (`ProductionAppCheckProviderFactory`, debug token), Auth | Move configure + App Check into `Services/FirebaseSetup` (it exists: `FirebaseSetup.configureIfNeeded`). **Conflicts with PR #235 (simulator App Check)** and the current uncommitted edit of this file |
| `SipTrack/Ads/TikTokSecret.swift` | FirebaseCore, FirebaseAppCheck | `FirebaseApp.app()?.options.projectID`, `AppCheck.appCheck().token` for a header | An `AppCheckTokenProvider` in Services, injected |
| `SipTrack/Store/AppStoreUpdate.swift` | FirebaseFirestore | `Firestore.firestore()` read of the minimum version | A `RemoteConfigService` / `RequiredUpdateService` in Services |
| `SipTrack/Social/SharedNight.swift` | FirebaseFirestore | `Timestamp` in `firestoreData` / decode | Mapping to and from Firestore moves to the service. The model keeps `Date`. |
| `SipTrack/Social/NightThread.swift` | FirebaseFirestore | `Timestamp` when decoding numbers and dates | Same |
| `SipTrack/Social/ActivityStore.swift` | FirebaseFirestore | listeners (`ListenerRegistration`), `FieldValue`, `Timestamp`, `FirebaseManager.shared.currentUserId` | Behind `SocialService` (like `FeedStore` in #229) |
| `SipTrack/Social/FriendsStore.swift` | FirebaseFirestore | 10 Firestore calls, 6 listeners, `FirebaseManager.shared` ×10 | Behind `SocialService`; the largest one (992 lines) |
| `SipTrack/Views/Social/ActivityPhotoView.swift` | FirebaseFirestore | reads one photo doc, checks `FirestoreErrorCode.permissionDenied` | `PhotoService.fetchPhoto(id:)` returning a typed error (#229 added `PhotoService`) |

Also not counted by the lock but Firebase-coupled: `Firebase/FirebaseManager.swift` uses `PostWarmUp` from `Views/Camera/PostPreviewScreen.swift`, so the Firebase layer depends on a view file.

### `.shared` left in `SipTrack/Views/` (99 counted by the lock, 103 including comment-adjacent hits)

By singleton:

| Singleton | Uses | Replacement |
|---|---:|---|
| `Haptics.shared` | 35 | `@Environment(\.haptics)` exists (`Services/HapticsEnvironment.swift`) |
| `NoticeCenter.shared` | 18 | an injected notice presenter (`SettingsEnvironment` already wraps notices for Settings) |
| `DataStore.shared` | 8 | story state → a `NightStoryStore` (StoriesView ×6, SummaryView ×2) |
| `ToastCenter.shared` | 7 | injected toast presenter |
| `FirebaseManager.shared` | 6 | services (`PhotoService`, `SocialService`, a `NotificationPrefService`, an `AdminPhotoService`) |
| `LaunchFeedState.shared` | 5 | environment object built in AppContainer |
| `FeedPhotoLoader.shared` | 4 | inject (FeedStore already holds a loader) |
| `AppTabBarVisibility.shared` | 4 | environment |
| `UIApplication.shared` | 3 | `openURL` environment / scene phase |
| `PhotoPostCenter.shared` | 3 | inject (camera block) |
| `AppTabBarCovers.shared` | 2 | environment |
| `WaterReminderManager.shared`, `TrackingPermission.shared`, `KeyboardPresence.shared` | 1 each | inject |

By file: `RootView` 17, `NightCameraView` 16, `StoriesView` 9, `AppTabsView` 8, `DrinkPickerList` 5, `SummaryView`/`HomeView`/`NightOverView`/`ActiveEventView`/`AppTabBar` 4, `SocialRootView`/`ActivityView`/`LaunchCover`/`CreateEventView` 3, `FeedView`/`ActivityPhotoView`/`PhotoReviewView`/`NightLogRemoval` 2, `SocialTabIcon`/`FriendActionDialogs`/`RecoveryPlanView` 1.

`Task.sleep` in Views (34): `RootView` 6, `SocialRootView` 4, `AppTabBar`/`DrinkPickerList` 3, `NightCameraView`/`NightGlass`/`ActivityView`/`ActivityPhotoView` 2, and 1 each in 10 others. Most are animation sequencing or polling. In Features these become `.task` + a `Clock` injected for tests, or `withAnimation(completion:)`.

---

## 5. Duplicated logic

| # | What | Copies | Proposal |
|---|---|---|---|
| 1 | **BAC as text** | 40 `String(format: "%.Nf")` sites. Named helpers: `BACText.friendly` (2 dp, floored), `NightFormat.bac` ("0.094%"), `GlanceTokens.bac` ("0.094"), `FriendNightFormat` BAC (`PostLogic.swift:9`), `PhotoStamp` (3×, incl. spoken), `StatsData:135`, `GoalsSnapshot:141`, `NightsRing:97`, `CoachStore:381`, `NightReview:105`, `NightOver:163`, `WarningSystem:73`; limits at 2 dp in `DrinkDriveLimitScreen` ×3, `SettingsKit:33`, `CountryDetectedSheet`, `LearnGuide`; in Views: `ActiveEventView` ×3, `NightOverView` ×3, `SummaryView` ×2, `StoryCards` ×3, `NightBACChart` ×2, `CreateEventView` ×4, `NightGlass`, `NightCameraView`, `HomeView`, `NightReportPDF` | One `BACFormat` in `Core/` (Watch- and widget-safe): `.glance` (floored 2 dp), `.precise` (3 dp), `.percent`, `.limit` (2 dp %), `.spoken`. Delete the Views copies with their files. |
| 2 | **Durations / "ago"** | `NightFormat.duration` ("5h 30m", min 1m), `FriendNightFormat.duration` (`PostLogic:13`), `NightReview.duration(minutes)` ("x min"), `DriveCountdown.compactText` ("~1h 20m"), `FriendNightFormat.ago` (`PostLogic:20`), `ActivityItem.ago` (`Social/Activity.swift:323`), `PostStatusLabel.text`, `LiveNowRow` "ended Xm/Xh"; spoken: `PostStatusLabel.spokenText`, `OutTonightCopy.spokenTimeOut`, `LiveNightPillText.spokenElapsed` | One `DurationFormat` (short, compact, ago, spoken) in `Core/` |
| 3 | **Building a night's BAC timeline** | `BACCalculator.bacTimeline(...)` is called with the same 8–10 arguments assembled by hand in `AppState:854`, `AppState:1037`, `CoachStore:341/446/517/576`, `MorningCheckIn:303`, `NightStats:64`, `NightReview:54` | `NightStats.timeline(_ log: NightLog, drinkTypes:profile:)` as the only entry point |
| 4 | **Peak BAC, two definitions** | `NightStats.peakBAC` → `estimatePeakBAC` (drinks only, no food), used by Calendar, Nights, Coach, `AppState.peakBAC`; vs `NightReview.peak` = max of the timeline **with food** (Summary, night screen); `SharedNight.peakBAC` = max of synced samples | The same night can show two different peaks. Pick one definition (timeline with food), then pin it in a test. **Bug risk.** |
| 5 | **BAC at a time** | `BACCalculator.interpolatedBAC` (canonical); thin wrappers `NightReview.bac(at:)`, `NightBACChartData.bac(at:)`; `SharedNight.bac(at:)` (grid samples, returns 0 past the end where the canonical one holds the last value); **Watch `WatchState.computeLocalBAC`**: linear `bac − β·h`, unlike the phone's Michaelis–Menten | Make the Watch extrapolate from the phone's projected points (it already compiles `BACCalculator`); align the out-of-range behaviour |
| 6 | **Drink count** | `reduce(0) { $0 + $1.quantity }` in 14 places: `Analytics` ×7, `ChallengeUtils` ×2, `NightReview:132`, `ReportAlcoholDose:66`, `StatsData:92`, `AppState:1042`, `MorningPlanDisplay:192`, `ActiveEventView:212`, `NightBACChart:102`; canonical `NightStats.totalDrinks` | `[DrinkEntry].drinkCount` extension in `Models/`, used everywhere |
| 7 | **Report text parsing** | `CoachReportParser` (`Features/Coach`), `NightReportParser` + `RecoveryAnalysisParser` + `AnalysisSection` (`Views/Summary/AIReportCard`), all splitting "HEADING: …" paragraphs | One parser with the union of headings (after the #225 / legacy decision) |
| 8 | **Drink icon → symbol / colour** | `DrinkType.sfSymbol` (Models); `FriendNightFormat.symbol(forIcon:)` builds a throwaway `DrinkType` to reuse it; `DrinkFormValues.iconNames` (reverse table); `DrinkLookup.sfSymbol(for: category)`; colours in `Views/Event/DrinkType+Color` (4 hex) vs the swatches of `DrinkFormContent` | A static `DrinkIcon` table (key → symbol, colour token) in Models/DesignSystem |
| 9 | **Two palettes** | `Constants/AppColors` (background, surface, accent `#F0A830`, danger, success `#2ED573`, water…) vs `DSColor`; `LiveActivityManager:67` hard-codes `"#2ED573"` for Sober instead of `IntoxicationStage.colorHex` | `AppColors` goes with Views; fix the Live Activity literal now |
| 10 | **Hex → colour** | `Color(hex:)` (`Glance/GlanceTokens:47`), `DSAvatarFill(hex:)`, `DrinkFormContent.color(_:)` (via `DSAvatarFill`), widgets' `stageColor` | Keep `GlanceTokens` (shared with widgets/Watch), route DS through it |
| 11 | **Press styles** | `ShutterPressStyle`, `HubCardPressStyle`, `ActivityRowPressStyle`, `CardPressStyle`, `PressableTile` vs `DSButtonStyle`/`DSPlainButtonStyle`/`DSListRowButtonStyle` | One `DSPressStyle(scale:dim:)` |
| 12 | **Avatars** | `AvatarView` (Views) vs `DSAvatar` | `DSAvatar` only |
| 13 | **BAC curves** | `NightBACChartCard` (Swift Charts), `NightCurveCard` (Features), `MiniBACCurve` (FeedPostCard), `ShareHourlyChart` (SummaryView), NightOverView's moon curve, `DSSparkline` | Two components: the full chart and a sparkline |
| 14 | **Night story state** | `DataStore.shared.loadNightStoryState` / `savedNightStoryVideo` read in both `SummaryView` and `StoriesView` | A small `NightStoryStore` |

---

## 6. Proposed order of work

### In flight first (merge or close before starting the blocks that touch the same files)

| PR | Touches |
|---|---|
| #228 session/profile stores, #230 coach/challenges/drinks stores, #229 feed store, #224 How am I going | already in `test/all-prs`; land them on dev |
| **#225 ReportsStore** | `AppState.swift` (−471), `AppContainer`, `SipTrackApp`, `HomeView`, `RootView`, `AIReportCard`, `SummaryView`, moves `Views/Recovery/*` → `Features/Recovery`, deletes `RecoveryBriefCard.swift` |
| #235 simulator signing | `SipTrackApp.swift` |
| #236 feed scroll | `Features/Social/SocialFeedContent.swift` |

### Blocks

Each block is one PR, or a few where sub-steps are listed. "AS" = touches `AppState.swift`.

| Block | Content | PRs | Depends on | Lock gain (approx.) |
|---|---|---|---|---|
| **B0 Housekeeping** | Delete `Models/NightRecovery.swift`, `ProfileNameLabel`, the empty bridging header (+2 pbxproj lines); move test-only helpers (§2) into tests; rename `SocialTabIcon.swift` → `SocialNotice.swift`; split `HubNightCard.swift` (`NightGoneCover` → camera, `PhotoNudgeRing` → tab bar, `HubCardPressStyle` → DS); move `ShareSheet` → `DesignSystem/Components`, `GuideHighlight` → DesignSystem (tokens), `DualCamera.swift` → `Services/Camera`, `RouteDestinations` → `Navigation/`; fix the Live Activity `"#2ED573"` literal | 1–2 | none | swift_lines −40; a few hex/radius |
| **B1 Settings & profile leftovers** | `ProfileStore.binding(_:)`; 10 Settings/Onboarding features read ProfileStore/SessionStore/DrinkCatalogStore; delete `AppState+Settings.swift`, the profile/country forwarders of AppState, and the `DrinksView`/`EditDrinkView` bridge (`RouteDestinationView` names `DrinksScreen` directly) | 1–2 | #228, #230 | app_state_in_features −10 |
| **B2 Nights into NightStore** (AS) | (a) `events` + read API (`activeEvent`, `visibleEvents`, `currentBAC`, `peakBAC`, totals, `nightReview`) on NightStore, injected in the environment, AppState forwards; (b) **LiveNightController**: BAC timer/`bacTick`, Live Activity, ceiling crossing, idle nights, warnings, water reminder; (c) readers move: Calendar, Stats, GettingStarted, EditEntry, Help, and delete `ChallengesView` + `CoachView` (Goals/Coach screens read NightStore); move `Core/DrinkGate`'s and `Core/NightReview`'s AppState extensions | 3 | #225 merged (both rewrite big parts of AppState), B1 | app_state_in_features −5, app_state_lines −500 |
| **B3 Live night screen** | (a) `NightStatsSheet` → `Features/Night/NightProgressScreen`, `NightLogRemoval` → NightStore; (b) `NightBACChart` → `Features/Night/Chart` on DS (shared by Night, Social, Summary, Friends); (c) `DrinkPickerList` + `DrinkType+Color` → `Features/Night/DrinkPicker` + `DSColor.Drink`; (d) `NightGlass` → `Features/Night/NightHero`; (e) `ActiveEventView` → `NightScreen` (banners, toasts, `OverLimitWarningSheet`, `PendingDrinkWarning` → Core) | 5 | B2 | font −100, padding −60, radius −25, ~3,000 lines of Views |
| **B4 New night & night over** | `CreateEventView` → `Features/Night/NewNightScreen`; `NightOverView` + host → `Features/Night/NightOver` | 2 | B2 (B3b for the chart, if the moon curve shares it) | font −44 |
| **B5 Nights tab** | `HomeView` → `Features/Nights/NightsScreen` (content already exists), `PeriodRing`/`NightTile`/`NightPhotoReel` into the feature | 1 | B2, #225 | swift_lines −150 |
| **B6 Summary & story** | (a) `SummaryView` → `SummaryScreen` (content exists), `SummaryShareCard` → Features/Summary on DS; (b) `NightReportPDF` → `Services/Export`; (c) `StoriesView`/`StoryCards` → `Features/Story` + `NightStoryStore`; (d) legacy reports: decide, then delete or reduce `AIReportCard` (one parser, `AnalysisEKGLine` → DS) | 3–4 | #225, B2, B3b (chart) | font −58, padding −76, hex −14, `.shared` −13 |
| **B7 Camera** | `NightCameraView` → `Features/Camera` (screen + content), `PostPreviewScreen`, `NightPhotoCapture` → PhotoPostCenter/service, `NightCameraPresence` → Navigation, `PostWarmUp` out of the view file, photo nudge out of AppState | 2–3 | B0 (DualCamera move), B2 (active night, BAC) | `.shared` −17, padding −28 |
| **B8 Social leftovers** | (a) **move only** (already DS-clean): `AddPhoneView`, `CountryPickerView`, `ChooseUsernameView`, `MessageComposer`, `FriendActionDialogs`, `CheersCover`, `PhotoPostCard`, `NightThreadSheet`, `FeedView` (→ `SocialFeedScreen`), `SocialRootView`; `showSocialNotice` → injected; (b) `ActivityView` + `ActivityPhotoView` → Features/Social/Activity on `PhotoService` (−1 Firebase import); (c) `FeedPostCard` + `FriendNightView` → Features/Friends (shared night), `AvatarView` → `DSAvatar` | 3 | #229, #236; B3b for the chart used by `FriendNightView`/`FeedPostCard` | firebase −1, padding −25 |
| **B9 Social data behind services** | `FriendsStore`, `ActivityStore` → `SocialService` listeners; `SharedNight`/`NightThread` lose `Timestamp` (mapping in the service); `AppStoreUpdate` → `RequiredUpdateService`; `TikTokSecret` → App Check token provider; `SipTrackApp` Firebase setup → `Services/FirebaseSetup` | 3 | #229; `SipTrackApp` part after #235 | firebase_imports −7 (to 0) |
| **B10 AppState remainder → delete AppState** (AS) | Shared night + profile stats → `SharedNightPublisher` / `ProfileStatsPublisher`; `push`/`retrySync` → SessionStore sync queue; `applyCloudData` → per-store `apply`; startup/unlock/sign-out → AppContainer; delete `AppState.swift` and the `environmentObject(appState)` | 2–3 | B2, #225, B9 (social service) | app_state_lines → 0 |
| **B11 Tab bar & root** | (a) `RouteDestinationView` out of `RootView` into `Navigation/` (pure move; **do it early**: every screen PR edits one line of it); (b) `AppTabBarVisibility`, `AppTabBarCovers`, `KeyboardPresence`, `LaunchFeedState` → environment; (c) `AppTabBar` + `AppTabsView` onto DS tokens; (d) `RootView`, consent, update wall, `LaunchCover`, `RestoringProfileView` → `Features/Root`; `AppTab` → `Navigation/` | 3–4 | (a) none; (b–d) after B3–B8, since `AppTabsView` hosts Camera, NewNight, Social and Nights | `.shared` −30, `Task.sleep` −10 |
| **B12 Admin & Constants** | `PhotoReviewView` → `Features/Settings/Help/PhotoReview` on an `AdminPhotoService`; `AppNotice.swift` (toast/notice host, 1,227 lines, 36 offending lines) onto DS tokens; delete `AppColors` once Views is gone | 2 | (admin) none; (AppColors) last | font −19, padding −34 |

### Suggested sequence

```
now:       land #224 #228 #229 #230 → #225 → (#235, #236)
wave 1:    B0 ─┬─ B1 ─┬─ B11a (route table move)
               │      │
wave 2:        └──────┴─ B2a → B2b → B2c                B12-admin   B8a
wave 3:    B3a → B3b ─┬─ B3c → B3d → B3e                B9 (non-SipTrackApp parts)
                      ├─ B4
                      ├─ B5
                      ├─ B6
                      └─ B8b/B8c
wave 4:    B7 (after B3e)   B10 (after B2 + B9)
wave 5:    B11b–d → B12 (AppColors) → delete SipTrack/Views/
```

### What cannot run in parallel (shared files)

| Shared file | Blocks / PRs that edit it | Rule |
|---|---|---|
| `State/AppState.swift` | #225, B1 (forwarders), B2 (a/b/c), B7 (photo nudge), B10 | One at a time. #225 first, then B1, then B2. B7 and B10 after B2. |
| `Views/RootView.swift` (`RouteDestinationView`) | #225, B1, B2c, B3e, B4, B5, B6, B11 | Do **B11a** first (move the table to `Navigation/`). After that each screen PR changes one `case` line, and the conflicts are trivial. |
| `Views/AppTabsView.swift` | B4 (NewNight sheet), B5 (Nights root), B7 (camera), B8a (SocialRootView), B11 | Sequence B4/B5/B7/B8a, or accept one-line conflicts; B11c last |
| `Views/AppTabBar.swift` | B8b (bell/badge), B8c (avatar), B7 (photo nudge ring), B11c | B11c last |
| `SipTrack/SipTrackApp.swift` | #225, #235, B2a (inject NightStore), B7 (`NightPhotoCapture`), B9 (Firebase setup), B10 | serialize: #235 → #225 → B2a → … |
| `App/AppContainer.swift` | #225, B2, B9, B10, B11b | serialize |
| `Views/Event/ActiveEventView.swift` | B2 (readers), B3a, B3c, B3d, B3e | B3 sub-PRs in order |
| `Views/Event/NightBACChart.swift` (consumers in Night, Social, Friends, Summary) | B3b, then B6, B8c | B3b before B6 and B8c |
| `Views/Summary/SummaryView.swift`, `AIReportCard.swift` | #225, B6 | B6 after #225 |
| `Views/Home/HomeView.swift` | #225, B2c, B5 | B5 after both |
| `Features/Social/SocialFeedContent.swift` | #236, B8a | B8a after #236 |
| `Social/FriendsStore.swift` | B9, B10 (shared night / postingIdentity) | B9 before B10 |
| `scripts/architecture-lock.json` | none (never edited on a branch) | lowered on dev only |

Blocks that are safe in parallel with almost everything: **B0** (it touches only the files it moves; coordinate the `HubNightCard` split with B7/B11), **B12-admin**, **B8a** (moves, once #236 is in), and **B9** except its `SipTrackApp` part.

# Architecture

The target shape is in `docs/REFACTOR_PLAN.md` ("Definition of done"); the audit that started it is `docs/REFACTOR_MAP.md`. This page is how the code is laid out today and the rules each layer follows. When this page and the code disagree, the code wins: fix this page in the same PR.

## Targets

- `siptrack`: the app. `SipTrack/` and `Firebase/` are synchronized folders: a file on disk is in the target. Never register a file in `project.pbxproj`.
- `SipTrack Watch Watch App`: compiles only the `SipTrack/` files listed in the "Exceptions for "SipTrack" folder in "SipTrack Watch Watch App" target" set of `project.pbxproj` (BAC, its format, the cloud ledger, models, `Storage/AppStorage.swift`...). A file there must build for watchOS: no UIKit, no Firebase. A new file the Watch needs goes in that list; a type used by one of those files must be in it too.
- `SipTrackWidgets`, `SipTrackActivityKit`: the widgets and the Live Activity.
- `siptrackTests` (Swift Testing, `@Test`, `#expect`), `siptrackUITests` (the walkthrough, see CLAUDE.md).

## Layers, from the bottom

A layer uses the ones below it, never above. The lock counts the breaks it can see.

| Folder | Holds | May not |
|---|---|---|
| `Models/` | Codable values: `NightEvent`, `DrinkEntry`, `DrinkType`, `UserProfile`... | import SwiftUI or UIKit (lock: `ui_imports_in_core_models`) |
| `Core/` | Pure rules: `BACCalculator`, `BACFormat`, `IntoxicationStage`, `CloudLedger`, `NightReview`... | import SwiftUI/UIKit; name a view, a store or `AppLifecycle` |
| `Storage/` | `DataStore`, the phone's JSON files, one per list (`siptrack_events.json`...) | know about the network |
| `Services/` + `Firebase/` | Protocols for everything outside the process (`CloudSyncService`, `AuthService`, `SocialService`, `LiveNightSystem`...) and their Firebase/system implementations. The only place that imports Firebase (lock: `firebase_imports_outside_services`) | hold app state |
| `Features/<Area>/` | A store per domain (`NightStore`, `DrinkCatalogStore`, `ProfileStore`...) and its screens | name `AppState`/`AppLifecycle` (lock: `app_state_in_features`), use `.shared`, call `Task.sleep`, use literal styles |
| `State/` | What ties stores together: `AppLifecycle` (builds the stores, launch, unlock, sign-out), `AppServices`, `CloudSync`, `NightOperations`, `LiveNightController` | draw anything |
| `App/` | `AppContainer`, the composition root: the one place that builds long-lived objects, connects them, and may reach a legacy singleton to do it | — |
| `Navigation/` | `Route`, `Router`, `RouteDestinationView`, deep links | — |
| `DesignSystem/` | Tokens (`DSColor`, `dsText`, `DSSpacing`, `DSRadius`, `DSSize`) and components (`DSCard`, `DSListRow`, `DSButtonStyle`...) | literal values outside `Tokens/` |

`SipTrack/Social/` holds the social graph and photo posting (`FriendsStore`, `PhotoPostCenter`...), on its way into `Features/` and `Services/`.

## Stores

- `@MainActor @Observable final class`. They hold state and the rules for changing it. Effects outside the store (haptics, the cloud, notifications) are closures or protocols handed in, never reached for: `DrinkCatalogStore.beforeDoseChange`, `NightStore.sources`.
- Built in `AppLifecycle.init(services:)` or `AppContainer`, injected with `.environment(store)` in `SipTrackApp`, read by a screen with `@Environment(XStore.self)`.
- Everything a store reaches outside the process comes from `AppServices` (`State/AppServices.swift`): `live()` for the app, `TestApp` for tests. A new outside dependency is one more protocol in `Services/`, a property in `AppServices`, a fake in `siptrackTests/`.
- Persisted through a storage protocol (`NightStorage`), implemented by `DataStore`. A test hands in `DataStore(directory:)` over its own folder.
- Reading helpers that only compute go in an extension file (`NightStore+Reading.swift`).
- Cross-store operations ("delete a night: its drinks, photos, check-in, water reminder") are in `State/NightOperations.swift` or a `Features/…/…Actions` type, not in a view and not duplicated in two stores.

## Screens

Use the `new-screen` skill. Each screen is `<Name>Screen` (reads stores, owns navigation), `<Name>Content` (draws a `Model` of plain values) and `<Name>ScreenshotTests`. Styles come from tokens only; the app is dark, one typeface, amber `#F0A830` (`DSColor.accent`) for primary buttons and the alcohol level, green for "live".

## Rules that already bit us

- **One BAC.** `BACCalculator` is the only place that computes BAC and its peak, with food. A drink's dose is `entry.volumeOverrideMl ?? type.defaultVolumeMl` and `entry.abvOverride ?? type.defaultAbv`; a type that changes or goes must first freeze the dose into the drinks logged with it (`NightOperations.keepDose`).
- **Dates and times** are compared to the millisecond when they come back from Firestore (`CloudFields`).
- **Singletons** (`FirebaseManager.shared`, `DataStore.shared`, `NoticeCenter.shared`...) are legacy. Never add a use outside `App/`, `State/AppServices.live()` or `Services/`. Removing one is a good way to pay lines.
- **Concurrency.** The project builds with Swift 6 toolchain in Swift 5 mode. Stores are `@MainActor`. A default argument that builds a main-actor type fails in a nonisolated context: use an optional parameter and `?? Fake()` inside the init (see `TestApp`). Don't capture `self` in `@Sendable` closures; pass what the closure needs (`[nightStore]`).
- **Signed out** is a real mode: writes to the account do nothing and must not look like they succeeded (the cloud ledger is left alone while `uid` is nil).

# Testing

Every rule that matters (BAC, nights, sync, storage, the dates a night belongs to) has a test, and every bug fixed gets one that fails without the fix. Tests use Swift Testing: `@Test func aSentenceSayingWhatIsTrue()`, `#expect`, `#require`, suites as `struct`s, `@MainActor` when they touch stores.

## Isolation: a test never touches real data

Build the app for a test with `TestApp` (`siptrackTests/TestApp.swift`):

```swift
let app = TestApp()                           // its own folder under tmp/siptrack-tests, fakes everywhere
app.state.nightStore.events = [night("n1")]   // AppLifecycle and every store
app.cloud.calls                               // what the app sent to the "server"
app.liveNight.stillOutAnswer(eventId:)        // the lock screen, notifications... are fakes too
```

- `TestApp(now:storage:cloud:liveNight:)` takes optional parameters (a default value would build a main-actor type off the main actor). Pass your own `FakeCloudSync` to script its answers, or `storage:` to reopen the same folder as a second launch: `DataStore(directory: folder)`.
- A store on its own takes its storage protocol: `NightStore(storage: DataStore(directory: TestApp.folder()))`.
- Never in a test: `DataStore.shared`, `FirebaseManager.shared`, `UserDefaults.standard`, `AppLifecycle()` without services, the real notification center. If a store reaches one of those, inject it first (a protocol in `Services/`, a property in `AppServices`, a fake beside the others in `siptrackTests/`), in the same PR or one before it.
- No cleanup code: each `TestApp` has a new folder. A test that needs cleanup is not isolated.
- Time: pass `now:`; never sleep. To wait for the queue, yield in a bounded loop (`for _ in 0..<100 where calls.isEmpty { await Task.yield() }`) or use a suite's `settle(until:)` helper (`CloudSyncTests`).

## What to test

- A **rule**: its inputs and outputs, including the edges (signed out, empty list, the running night, a deleted type, a second account, offline).
- A **bug**: the exact scenario from the report or the review, named as a sentence: `aPullDoesNotBringBackADrinkDeletedWhileItRan`.
- A **screen**: a screenshot test (see `new-screen`), plus `static func` tests for its formatting and decisions.
- **Characterization** before a refactor of untested code: pin what it does now (`NightCharacterizationTests`), then refactor.

## Running

```bash
scripts/test-all.sh NightStoreTests CrossDeviceSyncTests   # while working: only the suites you touch
scripts/test-all.sh                                        # before a PR: every unit test, ~12 min, in the background
make shots SIM="iPhone 17e"                                # only the screenshot suites; PNGs in build/tests or build/screenshots
```

- Always the work simulator (`SIM`, default iPhone 17e in `test-all.sh`). `make` defaults to the owner's iPhone 18 Pro: always pass `SIM="iPhone 17e"` to `make`.
- One full run at a time on this Mac, and not while CI runs its simulator tests (`test-all.sh` waits for it). A test that "crashed with signal term" was killed by a simulator reset: `test-all.sh` reruns its suite alone once. Never call that a pass without the rerun.
- Read results from the result bundle (`build/tests/last-summary.json`, or `xcrun xcresulttool get test-results summary --path <bundle>`), not by grepping the log: the log's last "Test run with" line can be one chunk of the run.
- A failure in a test you did not touch is still yours to explain: run it alone, then on `origin/dev`. If it fails on dev too, say so in the PR and the report; don't hide it.

## Looking at the app

- `SIM="iPhone 17e" make sim` builds and runs. Drive it with the iOS simulator tool: `attach`, `launch`, `inspect` for text and state, `screenshot` for looks.
- The walkthrough (`siptrackUITests/AppWalkthroughUITests.swift`) is CI's signed-out tour of every tab. Change it only following CLAUDE.md ("App walkthrough").
- To show the owner a build, install it on their iPhone 18 Pro simulator only when they ask to see it; never drive or change anything on it.

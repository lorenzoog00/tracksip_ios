# TrackSip iOS

## How Claude works here

Before any change to this repository, load the `tracksip-engineering` skill (`.claude/skills/tracksip-engineering/SKILL.md`): the order of work, the architecture, cloud sync, testing, the line budget, CI and the safety rules. Then the skill for the task: `new-screen`, `senior-review`, `fix-review`, `ship-pr` or `release`.

Its rules hold for every session, every subagent and every worker, without anyone repeating them: reuse before you write, never drop an owner's feature to dodge a finding, nothing temporary committed, a deleted test replaced, no `try!`/`as!`/force unwraps, clean up temporary files, an independent senior review before every PR. A hook (`.claude/settings.json` → `scripts/pre-pr-check.sh`) checks the mechanical ones before each `git commit` and `gh pr create` and blocks the command until they pass.

The scripts it uses:

| Script | Does |
|---|---|
| `scripts/start-work.sh fix/name` | a worktree of its own from `origin/dev` |
| `scripts/test-all.sh [Suite…]` | the unit tests on the iPhone 17e simulator, waiting for CI to free the Mac, with a plain summary |
| `scripts/merge-queue.sh [--after N] M…` | merges PRs into dev once their CI is green |
| `scripts/render-pdf.sh page.html` | a report to PDF for the owner |
| `scripts/find-unused.sh` | declarations nothing uses, to pay for new lines |
| `scripts/run-demo.sh [--hour HH] [--morning]` | the app in demo mode on the iPhone 17e, for recording (see "Demo mode") |
| `scripts/pre-pr-check.sh` | the checks the hook runs before a commit or PR; blocks with the reason (its tests: `bash scripts/pre-pr-check.test.sh`) |


## Workflow: dev is local, main is TestFlight

The whole flow, step by step, is `docs/WORKFLOW.md`; `make` lists the commands.

1. A branch from `dev` for each change (`feature/…`, `fix/…`, `refactor/…`).
2. Try it locally: `make sim` (simulator), `make device` (an iPhone, cable or Wi-Fi), `make test`, `make check` (what CI checks).
3. Pull request into `dev`. CI builds the app and its tests on the owner's Mac; merge when green. `dev` never ships.
4. When `dev` is good to ship: `make release VERSION=x.y.z`. It makes `release/x.y.z` from `dev`, sets `MARKETING_VERSION` in all 14 entries and opens the pull request into `main`, whose CI runs every test.
5. Merging it uploads to TestFlight (`testflight.yml`) from the owner's Mac. `sync-dev.yml` then merges `main` back into `dev`, so `dev` carries the released version.

### Versions

- Every release raises `MARKETING_VERSION` to a number never uploaded. Apple rejects a version it has already approved or received for review (errors 90062 and 90186), and only at the last step. `make release` refuses a version that is not higher than `main`'s.
- The build number (`CURRENT_PROJECT_VERSION`) is a UTC timestamp, set by the upload: never bump it.
- Never change `MARKETING_VERSION` on a feature branch.

## Building on the owner's Mac

The owner's Mac is a self-hosted GitHub Actions runner with the label `tracksip`. The repository variable `MAC_RUNNER` decides whether it is used:

- `MAC_RUNNER=self-hosted` (normal): the macOS job of `ci.yml` and the upload of `testflight.yml` run on that Mac. Pull requests from forks never do: the repository is public, so a fork's code stays on GitHub's runners.
- Unset: both run on GitHub's `xcode-27` image. Unset it whenever the Mac is off or away, or every job waits for it. Build Hub is no longer used.
- The upload job imports the certificates from the secrets into a keychain of its own and, at the end, deletes it and puts back the owner's keychain search list.
- When a simulator hangs, `scripts/run-simulator-tests.sh` shuts down every simulator on the Mac and kills CoreSimulator. A simulator the owner has open during a CI run can close.
- The runner lives in `~/actions-runner`, runs as a launchd service (`./svc.sh status`), and takes Xcode from `DEVELOPER_DIR` and tools from `PATH` (Homebrew first, for Python 3.10+) in `~/actions-runner/.env`.

`scripts/release-local.sh` (`make testflight`) ships what is checked out to TestFlight by hand, without a merge: archive, export and upload, with the API key from `~/.appstoreconnect/private_keys/AuthKey_<id>.p8` and its IDs in `~/.tracksip/asc.env`. `--no-upload` stops at the `.ipa`. It never bumps `MARKETING_VERSION`.

## Adding files

`SipTrack/`, `Firebase/`, `siptrackTests/` and `siptrackUITests/` are synchronized folders in the Xcode project: a file there joins its target by being on disk. Do not register it in `siptrack.xcodeproj/project.pbxproj`.

- A file in those folders that must stay out of the build goes in `membershipExceptions` of the set "Exceptions for … folder in … target" of the target that owns the folder. Anything not listed is compiled, or bundled as a resource.
- A file of `SipTrack/` that the Watch app also compiles goes in the set for the "SipTrack Watch Watch App" target. That target does not own the folder, so there an entry adds the file.
- A pull request that changes `siptrack.xcodeproj` is also archived for a device, unsigned, by `ci.yml`.

## What CI runs

A pull request into `dev` only builds the app and its tests: a green check there means it compiles, not that the tests pass. All the unit tests and the walkthrough run on the `dev` → `main` release pull request.

- A screen pull request: add the label `screenshots` and push again. Only the screenshot suites run (about 26 tests instead of over 1,000, no walkthrough), and their PNGs land in the `screenshots` artifact as before.
- A screenshot suite is a test file that writes to `build/screenshots` and whose suite is named after the file, like `SettingsScreenshotTests` in `SettingsScreenshotTests.swift`. A new one is picked up without touching `ci.yml`.
- A change to logic the tests cover, such as BAC, nights or sync: run `make test` locally before the pull request. The label `run-tests` runs everything in CI too, at the cost of holding the owner's Mac for up to an hour; it wins over `screenshots`.
- A test that fails on the release pull request may come from any pull request merged since the last release. Fix it in `dev` before the release merges.
- Setting the repository variable `RUN_IOS_TESTS` to `true` runs them on every pull request again.

## App walkthrough

`siptrackUITests/AppWalkthroughUITests.swift` is a UI test that launches the real app in the CI simulator and uses it without an account: the welcome, "Not now", each tab of the bottom bar, the two ways to Create Account and back, a friend link. The step "Walk through the app (UI test)" of `ci.yml` runs it once the unit tests have passed, on the pull requests that run all of them (see "What CI runs").

- Each step is saved as a numbered PNG in `build/screenshots/walkthrough/`, in the `screenshots` artifact of the run. `steps.txt` there says what each step found, `hierarchy/` holds the app's accessibility tree at each step, and `monitor/load.txt` how loaded the Mac was meanwhile (`scripts/watch-simulator-load.sh`): a step that timed out waiting for the app on a runner with a load average in the hundreds says nothing about the app. Look at the PNGs after a change to a screen the walk visits: a green walk only says the labels were found.
- A failed walk shows as a warning on the run and does not fail the job, until it has stayed green over a few pull requests. Then remove `continue-on-error` from the step.
- It must stay signed out. The app talks to the production Firebase project: a step never types into a field, submits a form, signs in or grants a permission. Signed-in screens wait for a launch mode with fake services.
- To add a step: use the app (`openTab`, `tapBarButton`, or `reachableButton` for a button found by its label), then `expect` a text of the new screen, then `shot("name", of: app)`. Elements are found by the text on screen, taken from the view's code or from a `hierarchy/` file of the last run; the walk adds no accessibility identifiers to the app. `expect` and `check` record a failure and go on, so later steps still leave their screenshots.
- The tabs that are not open stay in the accessibility tree, with their texts and buttons. A text does not prove which tab is open, `tabIsOpen` does; and a button is tapped through `reachableButton`, which leaves out the ones that are not on screen.
- There is no Swift compiler outside CI, and the Build step compiles this file with everything else: a mistake in it fails the build for the whole pull request.
- The unit-test step keeps `-skip-testing:siptrackUITests`, so its test count does not include the walk.

## Demo mode

`scripts/run-demo.sh` builds the app (Debug), installs it on the iPhone 17e simulator and launches it with `-TracksipDemo YES`: the real app, signed in as Sofía Ramírez in Mexico City, with a night in progress (and its Live Activity), friends out tonight with photos, cheers and comments, friend requests, two months of past nights with photos, last night's story waiting for its morning check-in, Coach's reports and a goal. It is for recording marketing footage and, later, for walking through signed-in screens.

- Everything lives in `Demo/`, a synchronized folder compiled into the app in Debug only (`EXCLUDED_SOURCE_FILE_NAMES` in the Release configuration), so nothing of it ships. Its photos are drawn by `scripts/demo-images.py` (needs Pillow and numpy).
- Tonight is New Year's Eve ("Año Nuevo 🎆"): my toast was posted a minute and a half before Diego's, so the Social tab opens on their ¡Salud!. `--morning` is the morning after, with no night in progress: last night is "Año Nuevo", waiting for its check-in, whose plan (`DemoNights.morningPlan`) is fixed text. The first launch asks for tracking once; answer "Ask App Not to Track" and the simulator remembers it. Launch with the simulator unlocked: the night's Live Activity starts at launch and iOS refuses one from an app in the background. The first one asks to "Allow Live Activities"; the owner answers it.
- The demo is an app of its own: the script builds with `TRACKSIP_BUNDLE_SUFFIX=.demo`, so it installs as `com.lorenzoog.siptrack.demo` beside the real app, with its own files, defaults, notifications and Live Activity. `DemoWorld.isOn` also requires that bundle id, so `-TracksipDemo YES` does nothing in the real app.
- The demo never reaches Firebase or the network: `FirebaseSetup` leaves Firebase unconfigured, `FirebaseManager` holds an offline account whose server calls return first, `AppServices.launch()` swaps every service for `Demo/`'s, and `DemoNetwork` answers the demo's photo URLs and refuses every other request through `URLSession.shared`. A path that still reached Firebase stops the app instead of touching the project.
- Its world is written fresh at each launch into its own folder (`Application Support/TracksipDemo`), laid out around the time of the launch; changes made while recording (a drink, a cheers, a comment) last until the app quits. The simulator's real account data is not read or changed.
- `--hour 23` runs the app in the time zone where it is 23:xx now (the script sets the status bar to that time at launch, and it does not tick; `xcrun simctl status_bar booted clear` puts it back), so a night "started at 21:30" can be recorded at noon; the lock screen's own clock stays the Mac's. `--no-build` relaunches the last build; `xcrun simctl io booted recordVideo --codec=h264 demo.mov` records.
- A new service protocol needs a demo implementation in `Demo/` too, or the Debug build fails.

## New screens

A new or rebuilt screen follows the `new-screen` skill (`.claude/skills/new-screen/SKILL.md`): Mobbin references first, then `python3 scripts/new-screen.py <Name> [--section Folder]`, which writes the screen, its content view and its screenshot test on the design system.

## Architecture lock

`scripts/architecture-lock.py` runs in the Ubuntu job of `ci.yml`. It counts what the refactor is removing and compares each count with `scripts/architecture-lock.json`, which the script writes itself:

- In every Swift file of `SipTrack/` and `Firebase/`: `Font.system(size:)`, `Color(hex:`, a corner radius written as a number, a padding written as a number.
- In `SipTrack/Views/`: `.shared` and `Task.sleep`.
- The line count of `SipTrack/State/AppState.swift`.
- The lines of Swift under `SipTrack/` (`swift_lines`): the app may only get smaller. A screen pays for its lines by using the design system and by deleting the view it replaces.
- Files that reach past their layer, each counted once: a file outside `SipTrack/Services/` and `Firebase/` that imports a Firebase module (`firebase_imports_outside_services`), a file of `SipTrack/Features/` that names `AppState` (`app_state_in_features`), a file of `SipTrack/Core/` or `SipTrack/Models/` that imports SwiftUI or UIKit (`ui_imports_in_core_models`). When one rises, the script lists that rule's files and marks with `+` the ones that do not break it on the base (`ARCHITECTURE_LOCK_BASE`, `origin/dev` by default; CI passes the pull request's base).

A count may only go down. One that rises fails the pull request. One that falls passes, and the script reports the gain.

A branch never changes `scripts/architecture-lock.json`: run the script to check, never with `--update`, and when you merge `origin/dev` take dev's copy (`git checkout origin/dev -- scripts/architecture-lock.json`). The baseline is lowered on `dev`, several merges at a time, with `--update`, which only lowers numbers. Do not raise one by hand.

In `SipTrack/DesignSystem/` and `SipTrack/Features/` the limit is zero, and the script prints each offending line: styles come from the tokens (`DSColor`, `dsText`, `DSSpacing`, `DSRadius`, `DSSize`), no file uses `.shared`, and no file that imports SwiftUI calls `Task.sleep`. `SipTrack/DesignSystem/Tokens/` is left out: it is where the literal values live.

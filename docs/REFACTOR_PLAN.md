# Refactor plan

Goal: an app that reads as if senior developers planned and wrote it. No new features until this plan is done. The facts behind it are in `docs/REFACTOR_MAP.md` (the audit of 2026-12-21).

## Definition of done

- `SipTrack/Views/` is gone: every screen lives in `SipTrack/Features/` (a thin screen, a content view of plain values, a screenshot test) on the design system.
- `AppState` is gone: state lives in stores by domain, built in `AppContainer`, injected through the environment.
- Every lock count is 0 except `swift_lines`, which only goes down: no literal fonts, colors, radii or paddings outside `DesignSystem/Tokens/`, no `.shared` and no `Task.sleep` in views, Firebase only in `Services/` and `Firebase/`, no `AppState` in features, no UI imports in `Core/` or `Models/`.
- One implementation of each rule: BAC and its peak, time and BAC formatting, colors per BAC stage, the BAC timeline setup.
- Lower layers never reach up: `Core/`, `Models/` and `Firebase/` do not name a view or `AppState`.

## How every block is done

1. A branch from `dev`, one block per pull request, small enough to review in one sitting.
2. Each move is tried at once: `make sim` (or ⌘R) and the screen it touches is used in the simulator, logs read, before and after compared. Then `make check`.
3. A screen PR carries the `screenshots` label. A PR that moves logic tests cover gets `make test` locally first.
4. New lines are paid by deleting the code they replace, in the same PR. The lock never goes up and its baseline is never raised.
5. The simulator is signed in to the owner's production account: never post, log drinks or change settings on it unless the step is the test, and undo it right after.

## Order

Blocks that share files run one after another; the others can run side by side, each in its own worktree.

| # | Block | Pays lines by | Waits for |
|---|---|---|---|
| 0 | Land the open PRs: #229, #230, #228, #224, then #225, #234, #235, #236 | — | — |
| B0 | Housekeeping: dead code, test-only members, files in the wrong folder | deletions | — |
| B1 | Settings and Onboarding read ProfileStore; delete `AppState+Settings` and the Drinks bridge | deleting the bridges | #225 |
| B11a | Route table out of `RootView` into `Navigation/` | — | #225 |
| B2 | Nights into `NightStore` (3 PRs); a `LiveNightController` for the timer, Live Activity and warnings | deleting AppState's copies | B1 |
| B-BAC | One peak BAC (`NightStats.peakBAC` ignores food, `NightReview.peak` doesn't), one timeline setup, one BAC format | deleting the copies | B2 |
| B3 | Live night screen (5 PRs): stats sheet, shared BAC chart, drink picker, glass, the screen | deleting the old views | B2 |
| B4–B6 | New night and night over; Nights tab; Summary, story, PDF and old reports | deleting the old views | B2 |
| B7 | Camera | deleting the old views | B3 |
| B8 | Social leftovers: activity, friend night, `AvatarView` to `DSAvatar` | deleting the old views | #236 |
| B9 | Firebase only behind services | — | — |
| B10 | The rest of `AppState` to publishers, the sync queue and `AppContainer`; delete `AppState` | deleting it | B2–B9 |
| B11 | Tab bar and root, last: they host every tab | deleting the old views | all screens |
| B12 | `AppNotice` on tokens, delete `AppColors`, admin photo review | deletions | B11 |

## Open question for the owner

The old per-night AI report and recovery brief (before Coach) still show on nights that have one. Their parsers duplicate `CoachReportParser`. Plan: show those old reports through the Coach parser and delete the old flow, not drop them.

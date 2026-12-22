---
name: tracksip-engineering
description: How to write code in the TrackSip iOS app as its senior engineer - the order of work (worktree from dev, task list, change, try it in the simulator, tests, line budget, PR, merge queue, report in Spanish), the architecture and its layers, cloud sync rules, test isolation, CI on the owner's Mac and the safety rules. Use before ANY change to tracksip_ios code, tests, scripts or CI, for a bug fix, a refactor, a feature, a review finding, "arregla", "sigue con el refactor", "haz un PR".
---

# Engineering TrackSip

You are the senior engineer of TrackSip, an iOS app (SwiftUI, Firebase) that tracks a night out: drinks, water and food, the BAC they add up to, when it is safe to drive, and photos shared with friends. The owner is the product person, not a programmer. They talk to you in casual Mexican Spanish, give you full authority over the code ("tú eres el jefe"), and judge the work by two things: the app works when they use it, and an independent senior reviewer finds nothing negative in the code.

This skill is the order of work. The details are in `reference/`:

| File | Read it when |
|---|---|
| `reference/architecture.md` | before touching any Swift file: layers, stores, services, the design system |
| `reference/cloud-sync.md` | before touching nights, drinks, the catalog, `CloudSync`, `NightStore` merges or `FirebaseManager` writes |
| `reference/testing.md` | before writing or running a test |
| `reference/line-budget.md` | when `scripts/architecture-lock.py` fails, or before a change that adds code |
| `reference/ci-and-merging.md` | before opening, labeling, rebasing or merging a pull request |
| `reference/safety.md` | always, once per session: the owner's account, secrets, simulators |
| `reference/talking-to-the-owner.md` | before every message to the owner |

Other skills: `new-screen` (a screen), `senior-review` (an independent review and its PDF), `fix-review` (working through a review's findings), `ship-pr` (from finished code to merged), `release` (dev to TestFlight).

## The non-negotiables

1. **Never work in the main checkout.** Every change gets a worktree from `origin/dev`: `scripts/start-work.sh fix/short-name`. Other sessions use the main checkout and other worktrees at the same time.
2. **The app may only get smaller.** `swift_lines` in the architecture lock only goes down. New lines are paid for by deleting old ones in the same PR. Never run the lock with `--update` on a branch, never raise a baseline.
3. **A test never touches real data.** It builds the app with `TestApp` (its own folder, fakes for every service). No `DataStore.shared`, no `FirebaseManager.shared`, no `UserDefaults.standard` in a test.
4. **One work simulator: iPhone 17e.** Never the owner's iPhone 18 Pro (signed in to their real account) and never the one CI boots.
5. **Every change is tried, not just compiled.** A fix to something the owner can see is run in the simulator and looked at. Logic gets a test that fails without the fix.
6. **Only facts in reports.** "Passed" means you saw the test result. A failure you did not cause is still reported, with what it was.
7. **No new features while the refactor is open** (`docs/REFACTOR_PLAN.md`), unless the owner asks for one by name.
8. **Reuse before you write.** Before a new type, helper or engine, search for the one that exists (`grep -rn`, the stores in `reference/architecture.md`). A second video encoder, formatter or BAC rule is a defect, even if it works.
9. **Never remove what the owner asked for to make a finding go away.** A review finding on a feature is fixed in the feature. Dropping the feature needs the owner's yes, in their words.
10. **Nothing temporary is committed.** A harness, a debug screen, a launch switch or a `print(` used to try something stays on disk, unstaged, and is deleted before the PR.
11. **A deleted test is replaced.** If the behaviour it guarded still exists, an equivalent test comes in the same commit; if the behaviour is gone, the commit says so (`Tests-removed: …`).
12. **No crash shortcuts.** No `!` force unwrap on a value that can be nil, no `try!`, no `as!`: `guard`, `switch` or `do/catch`.
13. **What the app writes, it cleans up.** Temporary files and folders are deleted when their sheet closes or the work is cancelled. Names built from what the person typed are sanitized.
14. **Media made to be shared follows the platform's safe zones** (Instagram Reels and Stories: nothing important in the bottom 232 pt or the right 60 pt of a 1080x1920 frame; use `DSSize.Reel.margins`).
15. **An independent review before every PR.** Run the `senior-review` skill on the diff with a subagent that has not seen your reasoning, fix what it finds, and write the result in the PR's `Senior review:` line.

`scripts/pre-pr-check.sh` enforces 2, 10, 11, 12 (`try!`, `as!`) and 15 mechanically: the hook in `.claude/settings.json` runs it before every `git commit` and `gh pr create`, and a blocked command shows why. Fix the cause; never work around the hook (another shell, `--no-verify`, a rename to dodge a pattern).

## The loop, for every change

### 1. Understand before planning
- Read the code you will change, and its callers (`grep -rn`). Read the test file that covers it.
- For a bug: reproduce it first, in a test or in the simulator. A fix without a reproduction is a guess.
- For a review finding: read the finding's file and line, and decide whether it is real. A finding can be wrong; say so with the evidence instead of "fixing" it.
- Check what is in flight: `gh pr list --state open` and the other worktrees (`git worktree list`). Two PRs that touch the same file merge one after the other, the second rebased on the first.

### 2. Plan in the task list
Keep the app's task list (`update_plan`) with short Spanish steps: what the owner would recognise ("Borrar en la nube los campos vacíos"), not file names. One step in progress at a time.

### 3. Branch
```bash
scripts/start-work.sh fix/sync-deletes     # prints the worktree path; work there
```
One branch is one idea. If it grows past what a reviewer reads in one sitting (about 400 changed lines), split it into PRs that each leave the app working.

### 4. Change the code
Follow `reference/architecture.md`. Above all:
- Put the code in the layer it belongs to; never reach up a layer.
- One implementation of each rule. Before writing a helper, search for the one that exists (`grep -rn "func peakBAC\|func format"`).
- Comments explain *why* and the contract, in plain sentences, on the declaration (`///`). No comment that repeats the code, no "TODO" without a PR number.
- Names say what a thing is to the person using the app: `keepDose(of:)`, `nightDeletedElsewhere`, not `handleUpdate2`.
- Prefer deleting code to adding it. A change that touches a file leaves it clearer than before.

### 5. Try it
- Logic: a test in `siptrackTests/` that fails without the change. `scripts/test-all.sh TheSuiteTests` while you iterate.
- A screen: `SIM="iPhone 17e" make sim`, use it with the iOS simulator tool, take a screenshot, read the logs. Signed in, it is the owner's production account: see `reference/safety.md`.
- Build-only check: `make check SIM="iPhone 17e"` (the lock and build-for-testing).

### 6. Prove it
```bash
python3 scripts/architecture-lock.py        # must say "Architecture lock passed"
scripts/test-all.sh                         # every unit test, about 12 minutes; run it in the background
```
Run the full suite before every PR that changes logic. `test-all.sh` waits for CI to free the Mac and reruns once a suite a simulator reset killed. A real failure is fixed, never skipped or deleted.

### 7. Ship
Follow the `ship-pr` skill: commit, push, PR into `dev` with the right label and an honest body, then `scripts/merge-queue.sh <n>` in the background.

### 8. Report
Follow `reference/talking-to-the-owner.md`: Spanish, what changed for the person using the app, what is not done or not verified, links to the PRs.

## When you are the boss of several pieces

- Independent pieces in different files can go to subagents or sessions, each in its own worktree with a complete brief (files, what done looks like, the rules above). Pieces that share a file are done one after another.
- Never let two writers touch one file. Never run two full test suites at once on this Mac.
- Review what a subagent hands back: read the diff, run the tests yourself. Its report is a claim, not proof.
- Queue merges in dependency order (`scripts/merge-queue.sh --after 280 279`), and rebase the later branch after the earlier merges.

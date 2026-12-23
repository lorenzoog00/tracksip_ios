# CI, pull requests and merging

The facts are in CLAUDE.md ("Building on the owner's Mac", "What CI runs"); this is how to use them.

## Branches

- `dev`: where every PR goes. Tested locally; never uploads anywhere.
- `main`: TestFlight. Only the release PR (`release` skill) goes into `main`. Never merge or push anything else there.
- Work branches: `fix/…`, `feature/…`, `refactor/…`, `test/…`, `tools/…`, `docs/…`, each in its own worktree (`scripts/start-work.sh`).

## CI on a pull request into dev

- Runs on the owner's Mac (self-hosted runner `tracksip`), one job at a time.
- No label: builds the app and its tests, runs the lock and the backend checks. Green means it compiles.
- `run-tests`: every unit test and the walkthrough. Add it to any PR that changes logic (BAC, nights, sync, storage, stores).
- `screenshots`: only the screenshot suites; their PNGs land in the `screenshots` artifact. For screen PRs. `run-tests` wins over it.
- A change to `siptrack.xcodeproj` is also archived for a device.

## Merging

```bash
scripts/merge-queue.sh 283                 # in the background; merges once CI is green
scripts/merge-queue.sh --after 282 283     # 283 after 282 has merged
```

- The queue re-runs a failed CI once. A second failure, it skips: read it (`gh run view <id> --log-failed`).
- "The self-hosted runner lost communication" or a "Save SwiftPM cache" failure is the Mac, not the code: usually another heavy job (your own full test run) was running. Re-run it when the Mac is free (`gh run rerun <id>`).
- PRs that depend on each other merge in order. After the first merges, rebase the next (`git fetch origin && git rebase origin/dev`), resolve conflicts keeping both sides' intent, take dev's `architecture-lock.json`, re-run the lock and the tests, and push with `--force-with-lease`.
- A PR you stop (found a bug in it): `gh pr ready <n> --undo` to make it a draft and stop its queue. Say why in a PR comment.
- Never enable auto-merge, never merge into `main`, never merge a PR whose CI you have not seen green.

## Pull request text

Title: what it does, in the imperative ("Bring back kept records once they read again"). Body, for the reviewer:

```
<Why: the problem, in a sentence or two, from the user's side or the review finding.>

**Now:** what changes, as short bullets.
**Not covered:** what it leaves out on purpose, and why.
**Checks:** full suite N tests passed on iPhone 17e; architecture lock passed (M below the baseline); anything not verified.
Senior review: N findings from an independent reviewer, all fixed (or what is left, and why).

🤖 Generated with [Claude Code](https://claude.com/claude-code)
```

Every commit message ends with the `Co-Authored-By` line from the session's attribution reminder.

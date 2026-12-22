# The line budget and the architecture lock

`scripts/architecture-lock.py` runs on every pull request. Each count may only go down; the baseline is `scripts/architecture-lock.json`, lowered on `dev` only, with `--update`, several merges at a time. On a branch: run it to check, never with `--update`, and when merging `origin/dev` take dev's copy (`git checkout origin/dev -- scripts/architecture-lock.json`).

Every count is zero except `swift_lines`: all Swift lines under `SipTrack/`. The app only gets smaller. A change that adds behaviour pays for it by deleting at least as many lines in the same PR.

**Several open PRs share the budget.** Each PR is checked against the baseline, not against the others: two PRs that each fit can fail together. Before opening one, count what the PRs ahead of it in the queue add (`git diff origin/dev...<their-branch> --stat -- SipTrack`), and leave room.

## How to pay, best first

1. **Delete what is dead.** `scripts/find-unused.sh` lists declarations used once; check each (protocol requirements and system callbacks are used without being named).
2. **Merge duplicates.** Two functions that do the same with different types become one generic (`NightStore.merge`, `DataStore.edit`). Two copies of a rule become one, and the callers use it.
3. **Delete the old view** a new screen replaces, in the same PR.
4. **Replace boilerplate**: a struct whose fields each have a doc comment can carry one comment for the group; five lines of load-change-save become a call to a helper.
5. **Tighten comments** that say what the code already says. Keep the ones that say why, the contract, or a trap.

Never: join statements with `;`, put a long expression on one line to save lines, delete a test, delete a comment that explains a trap, or move Swift out of `SipTrack/` to escape the count (`Firebase/` and tests are not counted; moving code there to hide it is cheating the owner's rule).

## When it fails

```
swift_lines: 53231, the baseline allows 53143. This change adds 88; take them out.
```

Read your diff (`git diff origin/dev --stat -- SipTrack`), find what grew most, and pay there first. Re-run the lock after each step. Then re-run the tests: shortening code is a change.

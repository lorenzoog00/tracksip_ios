---
name: ship-pr
description: Take a finished TrackSip change from its worktree to merged into dev - the checks before pushing, the commit, the PR text and label, the merge queue, rebasing what waits behind it, and the report. Use when a change is ready ("abre el PR", "mergéalo", "súbelo"), or as the last step of tracksip-engineering and fix-review.
---

# Ship a pull request

## Before pushing

1. `git fetch origin && git rebase origin/dev` in the worktree. On a conflict in `scripts/architecture-lock.json`, take dev's (`git checkout origin/dev -- scripts/architecture-lock.json`). Other conflicts: keep both sides' intent; read both commits if unsure.
2. `python3 scripts/architecture-lock.py` → "Architecture lock passed". Count the room left: the PRs ahead of yours in the queue share the same baseline.
3. `scripts/test-all.sh` (background, ~12 min) for any logic change → "N passed, 0 failed". For a screen-only change, at least its screenshot suite and `make check SIM="iPhone 17e"`.
4. `git diff origin/dev --stat` and read the whole diff once more: no debug prints, no leftovers, no file you didn't mean to touch, nothing under `functions/`, `.github/`, the rules or the version.
5. For a screen, the after screenshots looked at (see `new-screen`).
6. The independent review: the `senior-review` skill on `git diff origin/dev`, by a subagent that gets the diff and not your reasoning. Fix every real finding (or say with evidence why it is wrong), then run 2 and 3 again.

## Commit and push

```bash
git add -A SipTrack Firebase siptrackTests <other paths you changed>   # never `git add -A` blindly at the root
# then git commit in a separate command: the hook refuses `git add … && git commit` and `commit -a`,
# because before they run it cannot see what they will commit.
git commit -m "<What it does, imperative>

<Why, if the title doesn't say it.>

Co-Authored-By: <the line from the session's attribution reminder>"
git push -u origin <branch>            # --force-with-lease after a rebase of your own branch
```

## Open it

```bash
gh pr create --base dev --label run-tests --title "<imperative title>" --body "<body>"
```

- Label: `run-tests` for logic, `screenshots` for a screen, none for docs and tools.
- Body format: `tracksip-engineering` → `reference/ci-and-merging.md`. Say what was verified and what was not.
- The body must have a `**Checks:**` line and a `Senior review:` line ("Senior review: 3 findings, all fixed"). `scripts/pre-pr-check.sh` refuses the `gh pr create` without them, and refuses a commit that fails the lock or carries a harness, a launch switch, `print(`, `try!`, `as!` or a deleted test.

## Merge

```bash
scripts/merge-queue.sh <n>                   # Bash run_in_background; you are told when it ends
scripts/merge-queue.sh --after <m> <n>       # when it must wait for another PR
```

When it ends, read its output:
- `MERGED #n`: tell the owner, rebase whatever waits behind it, and queue that.
- `SKIP #n: CI …`: `gh run view <id> --log-failed`. The Mac (runner lost, cache save) → `gh run rerun <id>` once the Mac is free and queue again. The code → fix, push, queue again.
- `SKIP #n: mergeable=CONFLICTING` → rebase, re-check, push, queue again.

## After

- Remove your worktree once its PR is merged: `git worktree remove .claude/worktrees/<name>` (only your own).
- Report to the owner (`reference/talking-to-the-owner.md`): merged with a link, what changed for the user, what's next.

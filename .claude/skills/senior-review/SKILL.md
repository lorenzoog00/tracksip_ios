---
name: senior-review
description: Run an independent senior code review of TrackSip (all of dev, or the open PRs) the way the owner wants it - a fresh reviewer that does not see your reasoning, findings ranked by what they do to the person using the app, each one checked before it is reported, a grade, and a PDF in Spanish for the owner. Use when the owner asks for "otro examinador senior", "calificador", "revisión", "review", or when a block of the refactor is done.
---

# Senior review

The owner's bar for the refactor is that an independent senior reviewer has **no negative comments**. This review is that test, so it must be independent of you and honest: a review that only confirms your work is worthless to them.

## 1. Decide what is reviewed

- Default: `origin/dev` at its current commit, plus every open PR into dev (`gh pr list --base dev`).
- Write down the commit and PR numbers; they go on the report.
- Make a read-only worktree for the reviewer at that commit, so it is not disturbed by work in progress:
  ```bash
  git worktree add --detach .claude/worktrees/review-$(date +%m%d) origin/dev
  ```

## 2. Brief a fresh reviewer

Use the Agent tool with a **fresh** general-purpose agent (never a fork: it must not see your reasoning or the previous review's conclusions). Give it the code, not your opinion. The brief:

```
You are a senior iOS engineer reviewing TrackSip, a SwiftUI + Firebase app that tracks drinks
during a night out and computes blood alcohol (BAC) and when it is safe to drive. Wrong BAC or
lost data hurts real people. Review the code at <worktree path> (commit <sha>) and these open
pull requests: <gh pr diff N for each>.

Read CLAUDE.md, docs/REFACTOR_PLAN.md and .claude/skills/tracksip-engineering/reference/*.md
for the intended architecture and rules; judge the code against them AND against general senior
practice. Look hardest at:
1. Correctness that reaches the user: BAC and its peak, the driving time, nights and their
   dates, cloud sync between devices (deletes, edits, offline, sign out, a second account,
   the app killed mid-write), local files that fail to read.
2. Concurrency: main actor, tasks, races between a pull and a write, stale captures.
3. Data loss: anything that can drop, duplicate or resurrect a user's record.
4. Architecture: layers reaching up, singletons in features, duplicated rules, dead code.
5. Tests: do they test the risky paths; are they isolated from real data; are any flaky.
6. Security and privacy: the repo is public; secrets, personal data, Firestore writes.

For every finding give: severity (High: wrong BAC/driving time, data loss or a privacy leak a
user can hit; Medium: a real bug in a less common path, or a design flaw that will cause one;
Low: maintainability, test gaps, cleanup), file:line, the concrete scenario that goes wrong
(steps a user or a device takes), and the fix in one sentence. Say whether it was introduced by
an open PR (which) or already existed. Do not report style preferences as findings. Do not
edit any file.

Also list what is genuinely good (specific, with file names), and give a grade:
A (nothing to fix), A- (only lows), B+ (mediums, no highs), B (one or two highs),
B- (several highs), C (highs in BAC or data safety across the app).
Answer in English, as a list of findings then the good parts then the grade.
```

Run it in the background; do other work meanwhile, but don't merge anything it is reviewing until it reports.

## 3. Check every finding before reporting it

The reviewer's report is a claim. For each finding: open the file and line, follow the scenario, and decide:
- **Confirmed**: you can show the path (better: a failing test).
- **Wrong**: the code already handles it; note why, with the file and line, and drop it from the PDF (list it in a short "descartados" line if the owner might wonder).
- **Unsure**: keep it, marked as such.

Never lower a severity to look better. If you disagree with the grade, keep the reviewer's and say why you disagree in the note.

## 4. Act on it

- A PR with a High finding is stopped: make it a draft (`gh pr ready <n> --undo`), stop its merge queue, comment why.
- The rest of the plan follows the `fix-review` skill.

## 5. The PDF

1. Reports live in the **main checkout's** `build/review/` (`REVIEWS="$(git rev-parse --git-common-dir)/../build/review"`), never in a worktree that will be deleted. `ls "$REVIEWS"` shows the earlier ones; N is the next number. Copy `.claude/skills/senior-review/template.html` to `"$REVIEWS/revision-senior-<N>.html"`.
2. Fill it in Spanish, for the owner: each finding as what happens to the person using the app, then the fix. The table's order is the severity order.
3. `scripts/render-pdf.sh "$REVIEWS/revision-senior-<N>.html"`, read the PDF yourself (Read tool) to check it looks right, then send it with SendUserFile.
4. In the chat: the grade, how many highs, what you stopped, what you'll do next — three or four lines.

---
name: fix-review
description: Work through the findings of a TrackSip senior review - order them, reproduce each in a test, fix them in PRs grouped by area, keep the line budget, prove it with the full suite, then report what was done with each finding in a Spanish PDF. Use when the owner says "arregla los bugs", "arregla las altas", "arregla lo que dijo el calificador", or after the senior-review skill.
---

# Fixing a review

## 1. Order

- Highs first, then mediums, then lows. Within a level, the ones in an open PR before the ones that already existed (they block a merge).
- Group by area, one PR per group: the fixes to an open PR's code go on that PR's branch; fixes in other files go in their own PR. Never one giant PR.
- Put the plan in the task list in Spanish, one step per finding or small group ("Borrar en la nube los campos vacíos").

## 2. Each finding

1. **Reproduce it**: a test that fails for the finding's exact scenario, named as the sentence that should be true (`aPullDoesNotBringBackADrinkDeletedWhileItRan`). For something only visible on screen, a screenshot or a simulator run.
2. **Fix the cause**, not the symptom, in the layer it belongs to (`tracksip-engineering` → architecture). Look for the same bug elsewhere: a finding in nights is often also in drinks.
3. **Run the suites you touched** (`scripts/test-all.sh SuiteA SuiteB`). The new test passes, nothing else broke.
4. **If the finding is wrong**, don't change code: write down why, with file and line, for the report.
5. **If the right fix needs a decision from the owner** (something the user would see, a trade-off), don't guess: finish the rest, then ask one plain question with a recommended option.

## 3. Prove it

- `python3 scripts/architecture-lock.py`: fixes add lines; pay for them (`reference/line-budget.md`).
- `scripts/test-all.sh` in the background: the full suite.
- `ship-pr` for each PR. A stopped PR (draft) gets a comment listing the fixes, then `gh pr ready <n>` and the queue.

## 4. Report

1. Copy `.claude/skills/fix-review/template.html` to the main checkout's `build/review/arreglos-revision-<N>.html` (`"$(git rev-parse --git-common-dir)/../build/review"`), and fill it in Spanish: every finding of the review, in its order, with what was done and its state (Resuelto, Parcial with what is left, Pendiente with why, Descartado with why). The test count is the full suite's.
2. `scripts/render-pdf.sh …`, read it, send it.
3. Suggest the next independent review once the fixes are merged.

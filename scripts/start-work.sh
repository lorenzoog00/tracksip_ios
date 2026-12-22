#!/usr/bin/env bash
# Starts a change in a worktree of its own, made from origin/dev, so that several changes
# (and several Claude sessions) never share one checkout.
#
#   scripts/start-work.sh fix/water-reminder        -> .claude/worktrees/water-reminder
#
# The branch is named <type>/<what>: fix, feature, refactor, test, tools or docs, then
# lowercase words joined by dashes. It prints the worktree's path; work and commit there.
set -euo pipefail

BRANCH=${1:-}
fail() { echo "error: $*" >&2; exit 1; }
[[ "$BRANCH" =~ ^(fix|feature|refactor|test|tools|docs)/[a-z0-9]+(-[a-z0-9]+)*$ ]] \
  || fail "usage: scripts/start-work.sh <fix|feature|refactor|test|tools|docs>/<words-with-dashes>"

# The main checkout, also when this runs from inside another worktree.
MAIN=$(cd "$(git rev-parse --git-common-dir)/.." && pwd)
DIR="$MAIN/.claude/worktrees/${BRANCH#*/}"
[ ! -e "$DIR" ] || fail "$DIR already exists: finish or remove that worktree first."

git -C "$MAIN" fetch -q origin dev
if git -C "$MAIN" ls-remote --exit-code --heads origin "$BRANCH" > /dev/null; then
  fail "$BRANCH already exists on GitHub: pick another name, or check it out to continue it."
fi
git -C "$MAIN" worktree add -q -b "$BRANCH" "$DIR" origin/dev
echo "$DIR"
